import Foundation
import JavaScriptCore

enum ForwardWidgetError: LocalizedError, Sendable {
    case cloudflareWorkerScript
    case missingMetadata
    case invalidScript(String)
    case functionNotFound(String)
    case executionFailed(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .cloudflareWorkerScript:
            return "检测到这是一个 Cloudflare Worker 服务端脚本，无法直接在 iOS 本地运行。请先部署到 Cloudflare Workers，再通过它的 /widget.js 地址订阅导入。"
        case .missingMetadata:
            return "未在脚本中找到合法的 WidgetMetadata 定义。"
        case .invalidScript(let msg):
            return "JS 脚本解析失败：\(msg)"
        case .functionNotFound(let name):
            return "该插件未实现 \(name) 方法。"
        case .executionFailed(let msg):
            return "插件执行失败：\(msg)"
        case .timeout:
            return "插件请求超时，请检查网络或切换其他影视源。"
        }
    }
}

/// Dedicated URLSession delegate that suppresses HTTP 3xx redirects when `allow_redirects: false` is passed.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Wraps a `JSValue` so it can be transported back onto its owning serial JS queue under Swift 6 strict concurrency.
private struct UncheckedJSValue: @unchecked Sendable {
    let value: JSValue
}

/// Thread-safe state box for a single async JS invocation (avoids capturing mutable locals in `@Sendable` closures).
private final class JSInvocationState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var continuation: CheckedContinuation<Data, Error>?
    private var retainedVM: JSVirtualMachine?
    private var retainedContext: JSContext?

    init(continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
    }

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func retainRuntime(vm: JSVirtualMachine, context: JSContext) {
        lock.lock()
        defer { lock.unlock() }
        if !finished {
            retainedVM = vm
            retainedContext = context
        }
    }

    func finish(_ result: Result<Data, Error>, releaseOn queue: DispatchQueue) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        lock.unlock()

        queue.async { [weak self] in
            self?.releaseRuntime()
        }
        cont?.resume(with: result)
    }

    private func releaseRuntime() {
        lock.lock()
        retainedContext = nil
        retainedVM = nil
        lock.unlock()
    }
}

/// Thread-safe, sandboxed `JavaScriptCore` runtime for ForwardWidget / Rex JS video plugins.
/// Implements ForwardWidget APIs: `Widget.http.{get,post,head,put,delete,request}` (with `params` & auto JSON parsing),
/// `Widget.html.load` (Cheerio-compatible DOM selector), `Widget.dom`, `Widget.tmdb.get`, `Widget.storage`,
/// plus standard Web globals (`URL`, `URLSearchParams`, `fetch`, `TextEncoder`, `TextDecoder`, `atob`/`btoa`, `setTimeout`).
final class ForwardWidgetRuntime: @unchecked Sendable {
    static let shared = ForwardWidgetRuntime()

    private let noRedirectDelegate = NoRedirectDelegate()
    private lazy var defaultSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 28
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        return URLSession(configuration: cfg)
    }()

    private lazy var noRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg, delegate: noRedirectDelegate, delegateQueue: nil)
    }()

    private init() {}

    // MARK: - Cloudflare Worker Guard

    static func looksLikeCloudflareWorker(_ script: String) -> Bool {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExportFetch = trimmed.contains("export default") && trimmed.contains("fetch(")
        let hasWorkerGlobals = trimmed.contains("caches.default") || trimmed.contains("DecompressionStream")
        let hasWidgetMetadata = trimmed.contains("WidgetMetadata")
        return (hasExportFetch && !hasWidgetMetadata) || (hasExportFetch && hasWorkerGlobals)
    }

    // MARK: - Metadata Extraction

    func parseMetadata(script: String) throws -> CinemaPluginMetadata {
        if Self.looksLikeCloudflareWorker(script) {
            throw ForwardWidgetError.cloudflareWorkerScript
        }
        guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
            throw ForwardWidgetError.invalidScript("无法初始化 JavaScriptCore 引擎")
        }
        var caughtError: String?
        ctx.exceptionHandler = { _, exception in
            caughtError = exception?.toString()
        }
        installMinimalPrelude(in: ctx)
        ctx.evaluateScript(script)
        if let err = caughtError {
            throw ForwardWidgetError.invalidScript(err)
        }

        let probeJS = """
        (function() {
            var meta = (typeof WidgetMetadata !== 'undefined') ? WidgetMetadata : null;
            if (!meta || typeof meta !== 'object') return null;
            return JSON.stringify({
                meta: meta,
                hasSearchVideos: typeof searchVideos === 'function' || typeof search === 'function' || typeof searchVideo === 'function',
                hasLoadDetail: typeof loadDetail === 'function',
                hasLoadResource: typeof loadResource === 'function'
            });
        })()
        """
        guard let jsonStr = ctx.evaluateScript(probeJS)?.toString(),
              jsonStr != "null", jsonStr != "undefined",
              let data = jsonStr.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["meta"] as? [String: Any] else {
            throw ForwardWidgetError.missingMetadata
        }

        let id = (meta["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (meta["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedID = (id?.isEmpty == false) ? id! : "plugin.\(UUID().uuidString.prefix(8))"
        let resolvedTitle = (title?.isEmpty == false) ? title! : resolvedID
        let description = (meta["description"] as? String) ?? ""
        let author = (meta["author"] as? String) ?? "未知作者"
        let version = (meta["version"] as? String) ?? "1.0.0"
        let type = (meta["type"] as? String) ?? ""

        var modules: [CinemaPluginModule] = []
        if let rawModules = meta["modules"] as? [[String: Any]] {
            for (idx, mod) in rawModules.enumerated() {
                let mTitle = (mod["title"] as? String) ?? "分类 \(idx + 1)"
                let mDesc = (mod["description"] as? String) ?? ""
                let mFunc = (mod["functionName"] as? String) ?? ""
                let mID = (mod["id"] as? String) ?? "\(mFunc)-\(idx)"

                var parsedParams: [CinemaPluginParam] = []
                if let rawParams = mod["params"] as? [[String: Any]] {
                    for p in rawParams {
                        let pName = (p["name"] as? String) ?? ""
                        guard !pName.isEmpty else { continue }
                        let pTitle = (p["title"] as? String) ?? pName
                        let pType = (p["type"] as? String) ?? "input"
                        let pVal: String = {
                            if let s = p["value"] as? String { return s }
                            if let n = p["value"] as? NSNumber { return n.stringValue }
                            return ""
                        }()
                        var opts: [CinemaPluginParamOption] = []
                        if let rawOpts = p["enumOptions"] as? [[String: Any]] {
                            for o in rawOpts {
                                let ot = (o["title"] as? String) ?? ""
                                let ov: String = {
                                    if let s = o["value"] as? String { return s }
                                    if let n = o["value"] as? NSNumber { return n.stringValue }
                                    return ""
                                }()
                                if !ot.isEmpty || !ov.isEmpty {
                                    opts.append(CinemaPluginParamOption(title: ot.isEmpty ? ov : ot, value: ov))
                                }
                            }
                        }
                        parsedParams.append(CinemaPluginParam(
                            name: pName,
                            title: pTitle,
                            type: pType,
                            value: pVal,
                            options: opts
                        ))
                    }
                }
                modules.append(CinemaPluginModule(
                    id: mID,
                    title: mTitle,
                    description: mDesc,
                    functionName: mFunc,
                    params: parsedParams
                ))
            }
        }

        var hasSearch = (root["hasSearchVideos"] as? Bool) ?? false
        var hasResource = (root["hasLoadResource"] as? Bool) ?? false
        for mod in modules {
            let fnLower = mod.functionName.lowercased()
            if fnLower.contains("search") { hasSearch = true }
            if fnLower == "loadresource" || fnLower.contains("stream") || fnLower.contains("resource") {
                hasResource = true
            }
        }

        return CinemaPluginMetadata(
            id: resolvedID,
            title: resolvedTitle,
            description: description,
            author: author,
            version: version,
            type: type,
            modules: modules,
            hasSearchVideos: hasSearch,
            hasLoadDetail: (root["hasLoadDetail"] as? Bool) ?? false,
            hasLoadResource: hasResource
        )
    }

    // MARK: - High-Level Plugin Invocations (All Sendable Parameters & Return Types)

    func loadList(
        plugin: CinemaPluginRecord,
        functionName: String,
        params: [String: String],
        page: Int = 1
    ) async throws -> [CinemaItem] {
        var payload: [String: Any] = ["page": page]
        for (k, v) in params { payload[k] = v }
        let jsonArg = encodeJSONArgument(payload)
        let data = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            candidateFunctionNames: [functionName],
            argumentJSON: jsonArg,
            timeout: 25
        )
        let parsed = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? []
        return parseItems(from: parsed, plugin: plugin)
    }

    func searchVideos(
        plugin: CinemaPluginRecord,
        keyword: String,
        page: Int = 1
    ) async throws -> [CinemaItem] {
        let payload: [String: Any] = [
            "keyword": keyword,
            "query": keyword,
            "wd": keyword,
            "title": keyword,
            "page": page
        ]
        let jsonArg = encodeJSONArgument(payload)
        var candidates = ["searchVideos", "search", "searchVideo"]
        for mod in plugin.modules where mod.functionName.lowercased().contains("search") {
            if !candidates.contains(mod.functionName) {
                candidates.append(mod.functionName)
            }
        }
        let data = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            candidateFunctionNames: candidates,
            argumentJSON: jsonArg,
            timeout: 25
        )
        let parsed = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? []
        return parseItems(from: parsed, plugin: plugin)
    }

    func loadDetail(
        plugin: CinemaPluginRecord,
        link: String,
        fallback: CinemaItem
    ) async throws -> CinemaItem {
        let jsonArg = encodeJSONStringArgument(link)
        let data = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            candidateFunctionNames: ["loadDetail"],
            argumentJSON: jsonArg,
            timeout: 25
        )
        let rawObj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        let dict: [String: Any]? = {
            if let d = rawObj as? [String: Any] { return d }
            if let arr = rawObj as? [[String: Any]] { return arr.first }
            return nil
        }()
        guard let dict else { return fallback }

        var updated = fallback
        if let title = nonEmptyString(dict["title"]) { updated.title = title }
        if let desc = nonEmptyString(dict["description"]) { updated.overview = desc }
        if let poster = nonEmptyString(dict["posterPath"]) ?? nonEmptyString(dict["coverUrl"]) ?? nonEmptyString(dict["backdropPath"]) {
            updated.coverURL = poster
        }
        if let backdrop = nonEmptyString(dict["backdropPath"]) {
            updated.backdropURL = backdrop
        }
        if let videoURL = nonEmptyString(dict["videoUrl"]) ?? nonEmptyString(dict["url"]) ?? nonEmptyString(dict["playUrl"]) {
            updated.directVideoURL = videoURL
        }

        let rawEpisodes: [[String: Any]]? =
            (dict["episodeItems"] as? [[String: Any]])
            ?? (dict["childItems"] as? [[String: Any]])
            ?? (dict["episodes"] as? [[String: Any]])
            ?? (dict["playlist"] as? [[String: Any]])

        if let rawEpisodes {
            var eps: [CinemaEpisode] = []
            for (idx, ep) in rawEpisodes.enumerated() {
                let epTitle = nonEmptyString(ep["title"]) ?? nonEmptyString(ep["name"]) ?? "第 \(idx + 1) 集"
                let epLink = nonEmptyString(ep["link"]) ?? nonEmptyString(ep["id"])
                let epURL = nonEmptyString(ep["videoUrl"]) ?? nonEmptyString(ep["url"]) ?? nonEmptyString(ep["playUrl"])
                let epNum = intValue(ep["episode"]) ?? (idx + 1)
                let seasonNum = intValue(ep["season"]) ?? 1
                eps.append(CinemaEpisode(
                    index: idx,
                    title: epTitle,
                    season: seasonNum,
                    episodeNumber: epNum,
                    link: epLink,
                    directVideoURL: epURL
                ))
            }
            if !eps.isEmpty {
                updated.episodes = eps
            }
        }
        return updated
    }

    func loadResource(
        plugin: CinemaPluginRecord,
        item: CinemaItem,
        episode: CinemaEpisode?
    ) async throws -> [CinemaStreamOption] {
        var params: [String: Any] = [
            "title": item.title,
            "seriesName": item.title,
            "name": item.title,
            "keyword": item.title,
            "type": item.mediaType.rexTypeString,
            "mediaType": item.mediaType.rexTypeString
        ]
        if let orig = item.originalTitle, !orig.isEmpty {
            params["originalTitle"] = orig
        }
        if let year = item.year, !year.isEmpty {
            params["year"] = year
        }
        if let tmdbID = item.tmdbID {
            params["tmdbId"] = tmdbID
            params["id"] = String(tmdbID)
        }
        if let ep = episode {
            params["season"] = ep.season
            params["episode"] = ep.episodeNumber
            if let link = ep.link, !link.isEmpty {
                params["link"] = link
            }
            if let url = ep.directVideoURL, !url.isEmpty {
                params["videoUrl"] = url
            }
        } else {
            if let link = item.pluginLink, !link.isEmpty {
                params["link"] = link
            }
            if let url = item.directVideoURL, !url.isEmpty {
                params["videoUrl"] = url
            }
        }

        var candidates = ["loadResource"]
        for mod in plugin.modules {
            let fnLower = mod.functionName.lowercased()
            if (fnLower == "loadresource" || fnLower.contains("stream") || fnLower.contains("resource")) && !candidates.contains(mod.functionName) {
                candidates.append(mod.functionName)
            }
        }

        let jsonArg = encodeJSONArgument(params)
        let data = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            candidateFunctionNames: candidates,
            argumentJSON: jsonArg,
            timeout: 30
        )
        let parsed = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? []
        return parseStreamOptions(from: parsed, plugin: plugin)
    }

    // MARK: - Core Async JS Execution Engine

    private func encodeJSONArgument(_ dict: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func encodeJSONStringArgument(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let arrStr = String(data: data, encoding: .utf8),
              arrStr.count >= 2 else {
            return "\"\""
        }
        return String(arrStr.dropFirst().dropLast())
    }

    private func invokeAsyncFunction(
        script: String,
        pluginID: String,
        candidateFunctionNames: [String],
        argumentJSON: String,
        timeout: TimeInterval
    ) async throws -> Data {
        if Self.looksLikeCloudflareWorker(script) {
            throw ForwardWidgetError.cloudflareWorkerScript
        }

        let fnListJSON: String = {
            guard let data = try? JSONSerialization.data(withJSONObject: candidateFunctionNames),
                  let str = String(data: data, encoding: .utf8) else {
                return "[]"
            }
            return str
        }()
        let primaryName = candidateFunctionNames.first ?? "unknown"

        return try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.novelreader.cinema.js.\(UUID().uuidString)")
            let state = JSInvocationState(continuation: continuation)

            let timeoutItem = DispatchWorkItem {
                state.finish(.failure(ForwardWidgetError.timeout), releaseOn: queue)
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

            queue.async {
                guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
                    timeoutItem.cancel()
                    state.finish(.failure(ForwardWidgetError.invalidScript("无法创建 JS 运行环境")), releaseOn: queue)
                    return
                }
                state.retainRuntime(vm: vm, context: ctx)

                ctx.exceptionHandler = { _, exception in
                    let msg = exception?.toString() ?? "未知 JS 异常"
                    timeoutItem.cancel()
                    state.finish(.failure(ForwardWidgetError.executionFailed(msg)), releaseOn: queue)
                }

                self.installFullBridge(
                    in: ctx,
                    queue: queue,
                    pluginID: pluginID,
                    isCancelled: { state.isFinished }
                )

                let resolveBlock: @convention(block) (String) -> Void = { jsonPayload in
                    timeoutItem.cancel()
                    state.finish(.success(Data(jsonPayload.utf8)), releaseOn: queue)
                }
                let rejectBlock: @convention(block) (String) -> Void = { errMsg in
                    timeoutItem.cancel()
                    if errMsg.hasPrefix("__MISSING_FN__:") {
                        let missingName = String(errMsg.dropFirst("__MISSING_FN__:".count))
                        state.finish(.failure(ForwardWidgetError.functionNotFound(missingName)), releaseOn: queue)
                    } else {
                        state.finish(.failure(ForwardWidgetError.executionFailed(errMsg)), releaseOn: queue)
                    }
                }
                ctx.setObject(resolveBlock, forKeyedSubscript: "__hostResolve" as NSString)
                ctx.setObject(rejectBlock, forKeyedSubscript: "__hostReject" as NSString)

                ctx.evaluateScript(script)

                let invokeHarness = """
                (function() {
                    try {
                        var names = \(fnListJSON);
                        var fn = null;
                        for (var i = 0; i < names.length; i++) {
                            var cand = names[i];
                            try {
                                var evaled = (0, eval)("typeof " + cand + " === 'function' ? " + cand + " : null");
                                if (typeof evaled === 'function') { fn = evaled; break; }
                            } catch (_) {}
                        }
                        if (!fn) {
                            __hostReject("__MISSING_FN__:\(primaryName)");
                            return;
                        }
                        var arg = \(argumentJSON);
                        Promise.resolve(fn(arg)).then(function(res) {
                            try {
                                __hostResolve(JSON.stringify(res === undefined ? null : res));
                            } catch (serErr) {
                                __hostReject("结果序列化失败: " + String(serErr));
                            }
                        }).catch(function(err) {
                            __hostReject(err && err.message ? err.message : String(err));
                        });
                    } catch (syncErr) {
                        __hostReject(syncErr && syncErr.message ? syncErr.message : String(syncErr));
                    }
                })();
                """
                ctx.evaluateScript(invokeHarness)
            }
        }
    }

    // MARK: - JS Bridge Installation

    private func installMinimalPrelude(in ctx: JSContext) {
        let prelude = """
        var console = { log: function(){}, warn: function(){}, error: function(){}, info: function(){}, debug: function(){} };
        var Widget = {
            http: {
                get: function() { return Promise.resolve({ statusCode: 200, status: 200, headers: {}, data: "" }); },
                post: function() { return Promise.resolve({ statusCode: 200, status: 200, headers: {}, data: "" }); },
                head: function() { return Promise.resolve({ statusCode: 200, status: 200, headers: {}, data: "" }); },
                request: function() { return Promise.resolve({ statusCode: 200, status: 200, headers: {}, data: "" }); }
            },
            html: { load: function() { return function() { return { length: 0, text: function(){return "";}, attr: function(){return "";}, each: function(){}, find: function(){return this;} }; }; } },
            dom: { parse: function(){return 0;}, select: function(){return [];}, text: function(){return "";}, attr: function(){return "";} },
            tmdb: { get: function() { return Promise.resolve({}); } },
            storage: {
                get: function() { return Promise.resolve(null); },
                set: function() { return Promise.resolve(true); },
                remove: function() { return Promise.resolve(true); }
            }
        };
        """
        ctx.evaluateScript(prelude)
    }

    private func installFullBridge(
        in ctx: JSContext,
        queue: DispatchQueue,
        pluginID: String,
        isCancelled: @escaping @Sendable () -> Bool
    ) {
        let storagePrefix = "cinema.widgetStorage.\(pluginID)."

        let storageGet: @convention(block) (String) -> Any = { key in
            UserDefaults.standard.string(forKey: storagePrefix + key) ?? NSNull()
        }
        let storageSet: @convention(block) (String, JSValue) -> Bool = { key, value in
            if value.isNull || value.isUndefined {
                UserDefaults.standard.removeObject(forKey: storagePrefix + key)
            } else if let str = value.toString() {
                UserDefaults.standard.set(str, forKey: storagePrefix + key)
            }
            return true
        }
        let storageRemove: @convention(block) (String) -> Bool = { key in
            UserDefaults.standard.removeObject(forKey: storagePrefix + key)
            return true
        }
        ctx.setObject(storageGet, forKeyedSubscript: "__hostStorageGet" as NSString)
        ctx.setObject(storageSet, forKeyedSubscript: "__hostStorageSet" as NSString)
        ctx.setObject(storageRemove, forKeyedSubscript: "__hostStorageRemove" as NSString)

        // Spec-compliant binary/Latin-1 btoa & atob (preserves raw bytes for AES/XOR/RC4 video decryption scripts)
        let btoaBlock: @convention(block) (String) -> String = { input in
            var bytes = [UInt8]()
            bytes.reserveCapacity(input.utf16.count)
            var isLatin1 = true
            for unit in input.utf16 {
                if unit > 255 {
                    isLatin1 = false
                    break
                }
                bytes.append(UInt8(unit))
            }
            if isLatin1 {
                return Data(bytes).base64EncodedString()
            }
            return Data(input.utf8).base64EncodedString()
        }
        let atobBlock: @convention(block) (String) -> String = { input in
            let cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
            var padded = cleaned
            let rem = padded.count % 4
            if rem > 0 { padded += String(repeating: "=", count: 4 - rem) }
            guard let data = Data(base64Encoded: padded, options: .ignoreUnknownCharacters) else { return "" }
            return String(data: data, encoding: .isoLatin1) ?? ""
        }
        ctx.setObject(btoaBlock, forKeyedSubscript: "btoa" as NSString)
        ctx.setObject(atobBlock, forKeyedSubscript: "atob" as NSString)

        let setTimeoutBlock: @convention(block) (JSValue, Double) -> Int = { callback, delayMs in
            let safeDelay = max(0, min(delayMs.isFinite ? delayMs : 0, 20_000)) / 1000.0
            let token = Int.random(in: 1...Int.max)
            let wrappedCallback = UncheckedJSValue(value: callback)
            queue.asyncAfter(deadline: .now() + safeDelay) {
                guard !isCancelled() else { return }
                _ = wrappedCallback.value.call(withArguments: [])
            }
            return token
        }
        ctx.setObject(setTimeoutBlock, forKeyedSubscript: "setTimeout" as NSString)
        ctx.evaluateScript("function clearTimeout() {} function clearInterval() {} function setInterval(fn, ms) { return setTimeout(fn, ms); } function queueMicrotask(fn) { Promise.resolve().then(fn); }")

        let httpRequestBlock: @convention(block) (String, String, JSValue, JSValue, JSValue, JSValue) -> Void = {
            [weak self] method, urlString, bodyVal, optionsVal, resolveFn, rejectFn in
            guard let self else { return }
            let wrappedResolve = UncheckedJSValue(value: resolveFn)
            let wrappedReject = UncheckedJSValue(value: rejectFn)

            let options = optionsVal.toDictionary() as? [String: Any] ?? [:]
            let headers = options["headers"] as? [String: Any] ?? [:]
            let queryParams = options["params"] as? [String: Any]
            let base64Data = (options["base64Data"] as? Bool) ?? false
            let allowRedirects = (options["allow_redirects"] as? Bool) ?? (options["allowRedirects"] as? Bool) ?? true

            // Build final URL including `options.params` query parameters (Axios / ForwardWidget style)
            var resolvedURLString = urlString
            if let queryParams, !queryParams.isEmpty, var comps = URLComponents(string: urlString) {
                var items = comps.queryItems ?? []
                for (k, v) in queryParams {
                    if v is NSNull { continue }
                    items.append(URLQueryItem(name: k, value: "\(v)"))
                }
                comps.queryItems = items
                if let built = comps.url?.absoluteString {
                    resolvedURLString = built
                }
            }
            // Immutable snapshot so the completion handler below never captures a mutable `var`
            // (Swift 6 `SendableClosureCaptures`).
            let finalURLString = resolvedURLString

            guard let url = URL(string: finalURLString) else {
                queue.async {
                    guard !isCancelled() else { return }
                    _ = wrappedReject.value.call(withArguments: ["Invalid URL: \(finalURLString)"])
                }
                return
            }

            var req = URLRequest(url: url)
            req.httpMethod = method.uppercased()
            if let timeoutVal = options["timeout"] as? Double, timeoutVal > 0 {
                // Support both seconds (e.g. 15) and milliseconds (e.g. 15000)
                req.timeoutInterval = timeoutVal > 120 ? (timeoutVal / 1000.0) : timeoutVal
            } else {
                req.timeoutInterval = 18
            }

            var hasUserAgent = false
            var contentTypeLower = ""
            for (k, v) in headers {
                let valStr = "\(v)"
                req.setValue(valStr, forHTTPHeaderField: k)
                if k.lowercased() == "user-agent" { hasUserAgent = true }
                if k.lowercased() == "content-type" { contentTypeLower = valStr.lowercased() }
            }
            if !hasUserAgent {
                req.setValue(
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                    forHTTPHeaderField: "User-Agent"
                )
            }

            if method.uppercased() != "GET" && method.uppercased() != "HEAD",
               !bodyVal.isUndefined, !bodyVal.isNull {
                if bodyVal.isString, let bodyStr = bodyVal.toString() {
                    req.httpBody = bodyStr.data(using: .utf8)
                } else if let dict = bodyVal.toObject() as? [String: Any],
                          contentTypeLower.contains("application/x-www-form-urlencoded") {
                    var formComps = URLComponents()
                    formComps.queryItems = dict.map { URLQueryItem(name: $0.key, value: "\($0.value)") }
                    req.httpBody = (formComps.percentEncodedQuery ?? "").data(using: .utf8)
                } else if let obj = bodyVal.toObject(), JSONSerialization.isValidJSONObject(obj),
                          let data = try? JSONSerialization.data(withJSONObject: obj) {
                    req.httpBody = data
                    if contentTypeLower.isEmpty {
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    }
                }
            }

            let session = allowRedirects ? self.defaultSession : self.noRedirectSession
            let task = session.dataTask(with: req) { data, response, error in
                let errDesc = error?.localizedDescription
                let httpResp = response as? HTTPURLResponse
                let statusCode = httpResp?.statusCode ?? 200
                let responseURL = response?.url?.absoluteString ?? finalURLString
                var respHeaders: [String: String] = [:]
                var respContentType = ""
                if let allHeaders = httpResp?.allHeaderFields {
                    for (k, v) in allHeaders {
                        let ks = "\(k)"
                        let vs = "\(v)"
                        respHeaders[ks] = vs
                        respHeaders[ks.lowercased()] = vs
                        if ks.lowercased() == "content-type" {
                            respContentType = vs.lowercased()
                        }
                    }
                }
                let payloadData = data ?? Data()
                let rawText: String = {
                    if base64Data {
                        return payloadData.base64EncodedString()
                    }
                    return String(data: payloadData, encoding: .utf8)
                        ?? String(data: payloadData, encoding: .isoLatin1)
                        ?? ""
                }()
                let frozenHeaders = respHeaders
                let shouldTryJSON = !base64Data && (
                    respContentType.contains("json")
                    || rawText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                    || rawText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
                )

                queue.async {
                    guard !isCancelled() else { return }
                    if let errDesc {
                        _ = wrappedReject.value.call(withArguments: [errDesc])
                        return
                    }
                    var dataValue: Any = rawText
                    if shouldTryJSON,
                       let jsonObj = try? JSONSerialization.jsonObject(with: payloadData, options: [.fragmentsAllowed]) {
                        dataValue = jsonObj
                    }
                    let resultDict: [String: Any] = [
                        "statusCode": statusCode,
                        "status": statusCode,
                        "url": responseURL,
                        "headers": frozenHeaders,
                        "data": dataValue,
                        "body": dataValue,
                        "rawText": rawText
                    ]
                    _ = wrappedResolve.value.call(withArguments: [resultDict])
                }
            }
            task.resume()
        }
        ctx.setObject(httpRequestBlock, forKeyedSubscript: "__hostHttpRequest" as NSString)

        // Native TMDB config helper for `Widget.tmdb.get`
        let tmdbConfigBlock: @convention(block) () -> [String: String] = {
            let key = UserDefaults.standard.string(forKey: "cinema.tmdb.apiKey") ?? ""
            let base = UserDefaults.standard.string(forKey: "cinema.tmdb.baseURL") ?? "https://api.themoviedb.org/3"
            return ["key": key, "base": base]
        }
        ctx.setObject(tmdbConfigBlock, forKeyedSubscript: "__hostTMDBConfig" as NSString)

        ctx.evaluateScript(Self.bridgeBootstrapJS)
    }

    // MARK: - Complete ForwardWidget + Web Polyfill Bootstrap JS

    private static let bridgeBootstrapJS: String = #"""
    (function() {
        // 1. Safe JSON.parse: if Widget.http.get already auto-parsed JSON into an object,
        //    allow plugins that still write JSON.parse(res.data) to succeed seamlessly.
        var _origJSONParse = JSON.parse;
        JSON.parse = function(text, reviver) {
            if (text !== null && typeof text === 'object') {
                return text;
            }
            return _origJSONParse.call(JSON, text, reviver);
        };

        // 2. Console
        var __logs = [];
        globalThis.__widgetLogs = __logs;
        globalThis.console = {
            log: function() { if (__logs.length < 40) __logs.push(Array.prototype.slice.call(arguments).join(' ')); },
            warn: function() { if (__logs.length < 40) __logs.push('[WARN] ' + Array.prototype.slice.call(arguments).join(' ')); },
            error: function() { if (__logs.length < 40) __logs.push('[ERR] ' + Array.prototype.slice.call(arguments).join(' ')); },
            info: function() {},
            debug: function() {}
        };

        // 3. TextEncoder / TextDecoder (UTF-8)
        if (typeof globalThis.TextEncoder === 'undefined') {
            globalThis.TextEncoder = function TextEncoder() {};
            globalThis.TextEncoder.prototype.encode = function(str) {
                var utf8 = unescape(encodeURIComponent(String(str || '')));
                var arr = new Uint8Array(utf8.length);
                for (var i = 0; i < utf8.length; i++) arr[i] = utf8.charCodeAt(i);
                return arr;
            };
        }
        if (typeof globalThis.TextDecoder === 'undefined') {
            globalThis.TextDecoder = function TextDecoder() {};
            globalThis.TextDecoder.prototype.decode = function(bytes) {
                if (!bytes) return '';
                var u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
                var str = '';
                for (var i = 0; i < u8.length; i++) str += String.fromCharCode(u8[i]);
                try { return decodeURIComponent(escape(str)); } catch (_) { return str; }
            };
        }

        // 4. URLSearchParams & URL polyfill
        if (typeof globalThis.URLSearchParams === 'undefined') {
            function URLSearchParams(init) {
                this._entries = [];
                if (!init) return;
                if (typeof init === 'string') {
                    var s = init.charAt(0) === '?' ? init.slice(1) : init;
                    if (!s) return;
                    var pairs = s.split('&');
                    for (var i = 0; i < pairs.length; i++) {
                        var idx = pairs[i].indexOf('=');
                        var k = idx >= 0 ? pairs[i].slice(0, idx) : pairs[i];
                        var v = idx >= 0 ? pairs[i].slice(idx + 1) : '';
                        this._entries.push([decodeURIComponent(k.replace(/\+/g, ' ')), decodeURIComponent(v.replace(/\+/g, ' '))]);
                    }
                } else if (Array.isArray(init)) {
                    for (var j = 0; j < init.length; j++) this._entries.push([String(init[j][0]), String(init[j][1])]);
                } else if (typeof init === 'object') {
                    var keys = Object.keys(init);
                    for (var m = 0; m < keys.length; m++) {
                        if (init[keys[m]] !== undefined && init[keys[m]] !== null) {
                            this._entries.push([keys[m], String(init[keys[m]])]);
                        }
                    }
                }
            }
            URLSearchParams.prototype.append = function(k, v) { this._entries.push([String(k), String(v)]); };
            URLSearchParams.prototype.set = function(k, v) {
                k = String(k); v = String(v);
                var found = false, next = [];
                for (var i = 0; i < this._entries.length; i++) {
                    if (this._entries[i][0] === k) {
                        if (!found) { next.push([k, v]); found = true; }
                    } else next.push(this._entries[i]);
                }
                if (!found) next.push([k, v]);
                this._entries = next;
            };
            URLSearchParams.prototype.get = function(k) {
                for (var i = 0; i < this._entries.length; i++) if (this._entries[i][0] === k) return this._entries[i][1];
                return null;
            };
            URLSearchParams.prototype.getAll = function(k) {
                var out = [];
                for (var i = 0; i < this._entries.length; i++) if (this._entries[i][0] === k) out.push(this._entries[i][1]);
                return out;
            };
            URLSearchParams.prototype.has = function(k) { return this.get(k) !== null; };
            URLSearchParams.prototype.delete = function(k) {
                this._entries = this._entries.filter(function(e) { return e[0] !== k; });
            };
            URLSearchParams.prototype.forEach = function(cb) {
                for (var i = 0; i < this._entries.length; i++) cb(this._entries[i][1], this._entries[i][0], this);
            };
            URLSearchParams.prototype.toString = function() {
                return this._entries.map(function(e) {
                    return encodeURIComponent(e[0]) + '=' + encodeURIComponent(e[1]);
                }).join('&');
            };
            globalThis.URLSearchParams = URLSearchParams;
        }

        if (typeof globalThis.URL === 'undefined') {
            function URL(url, base) {
                var full = String(url || '');
                if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(full)) {
                    var b = String(base);
                    if (full.indexOf('//') === 0) {
                        var protoMatch = b.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)/);
                        full = (protoMatch ? protoMatch[1] : 'https:') + full;
                    } else if (full.charAt(0) === '/') {
                        var originMatch = b.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^\/?#]+)/);
                        full = (originMatch ? originMatch[1] : '') + full;
                    } else {
                        full = b.replace(/[^\/]*$/, '') + full;
                    }
                }
                var m = full.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#:]*)?(?::(\d+))?([^?#]*)(\?[^#]*)?(#.*)?$/);
                this.protocol = m ? m[1] : 'https:';
                this.hostname = m ? (m[2] || '') : '';
                this.port = m ? (m[3] || '') : '';
                this.host = this.port ? (this.hostname + ':' + this.port) : this.hostname;
                this.origin = this.protocol + '//' + this.host;
                this.pathname = m ? (m[4] || '/') : full;
                this.search = m ? (m[5] || '') : '';
                this.hash = m ? (m[6] || '') : '';
                this.searchParams = new URLSearchParams(this.search);
                Object.defineProperty(this, 'href', {
                    get: function() {
                        var qs = this.searchParams.toString();
                        return this.origin + this.pathname + (qs ? '?' + qs : '') + this.hash;
                    }
                });
            }
            URL.prototype.toString = function() { return this.href; };
            globalThis.URL = URL;
        }

        // 5. Lightweight Cheerio-compatible HTML DOM engine for Widget.html.load & Widget.dom
        function decodeEntities(s) {
            if (!s) return '';
            return String(s)
                .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
                .replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&nbsp;/g, ' ');
        }

        var VOID_TAGS = { area:1, base:1, br:1, col:1, embed:1, hr:1, img:1, input:1, link:1, meta:1, param:1, source:1, track:1, wbr:1 };

        function parseHTMLToTree(html) {
            var root = { tag: '#root', attrs: {}, children: [], parent: null, text: '' };
            var stack = [root];
            var str = String(html || '');
            var re = /<!--[\s\S]*?-->|<\/([a-zA-Z0-9:-]+)\s*>|<([a-zA-Z0-9:-]+)((?:\s+[^<>]*?)?)\s*(\/?)>|([^<]+)/g;
            var m;
            while ((m = re.exec(str)) !== null) {
                if (m[1]) {
                    var closeTag = m[1].toLowerCase();
                    for (var i = stack.length - 1; i > 0; i--) {
                        if (stack[i].tag === closeTag) { stack.length = i; break; }
                    }
                } else if (m[2]) {
                    var tag = m[2].toLowerCase();
                    var attrStr = m[3] || '';
                    var selfClose = Boolean(m[4]) || Boolean(VOID_TAGS[tag]);
                    var attrs = {};
                    var attrRe = /([a-zA-Z0-9_:-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
                    var am;
                    while ((am = attrRe.exec(attrStr)) !== null) {
                        var ak = am[1].toLowerCase();
                        var av = am[2] !== undefined ? am[2] : (am[3] !== undefined ? am[3] : (am[4] !== undefined ? am[4] : ''));
                        attrs[ak] = decodeEntities(av);
                    }
                    var node = { tag: tag, attrs: attrs, children: [], parent: stack[stack.length - 1], text: '' };
                    stack[stack.length - 1].children.push(node);
                    if (!selfClose) {
                        if (tag === 'script' || tag === 'style') {
                            var endIdx = str.toLowerCase().indexOf('</' + tag, re.lastIndex);
                            if (endIdx >= 0) {
                                node.children.push({ tag: '#text', attrs: {}, children: [], parent: node, text: str.slice(re.lastIndex, endIdx) });
                                var closeEnd = str.indexOf('>', endIdx);
                                re.lastIndex = closeEnd >= 0 ? closeEnd + 1 : str.length;
                            }
                        } else {
                            stack.push(node);
                        }
                    }
                } else if (m[5]) {
                    stack[stack.length - 1].children.push({
                        tag: '#text', attrs: {}, children: [], parent: stack[stack.length - 1], text: decodeEntities(m[5])
                    });
                }
            }
            return root;
        }

        function nodeText(node) {
            if (!node) return '';
            if (node.tag === '#text') return node.text;
            var out = '';
            for (var i = 0; i < node.children.length; i++) out += nodeText(node.children[i]);
            return out;
        }

        function nodeOuterHTML(node) {
            if (!node) return '';
            if (node.tag === '#text') return node.text;
            if (node.tag === '#root') return node.children.map(nodeOuterHTML).join('');
            var attrs = Object.keys(node.attrs).map(function(k) { return ' ' + k + '="' + node.attrs[k] + '"'; }).join('');
            if (VOID_TAGS[node.tag]) return '<' + node.tag + attrs + '>';
            return '<' + node.tag + attrs + '>' + node.children.map(nodeOuterHTML).join('') + '</' + node.tag + '>';
        }

        function matchesSimple(node, sel) {
            if (!node || node.tag === '#text' || node.tag === '#root') return false;
            var s = sel.trim();
            if (!s || s === '*') return true;
            // Strip pseudo selectors like :first, :nth-child(...) gracefully
            s = s.replace(/:[a-zA-Z-]+(\([^)]*\))?/g, '');
            if (!s) return true;
            var tagMatch = s.match(/^([a-zA-Z0-9_-]+)/);
            if (tagMatch && node.tag !== tagMatch[1].toLowerCase()) return false;
            var idMatch = s.match(/#([a-zA-Z0-9_-]+)/);
            if (idMatch && (node.attrs.id || '') !== idMatch[1]) return false;
            var clsRe = /\.([a-zA-Z0-9_-]+)/g;
            var cm;
            var nodeClasses = (' ' + (node.attrs['class'] || '') + ' ');
            while ((cm = clsRe.exec(s)) !== null) {
                if (nodeClasses.indexOf(' ' + cm[1] + ' ') < 0) return false;
            }
            var attrRe = /\[([a-zA-Z0-9_:-]+)(?:([*^$|~]?=)["']?([^"'\]]*)["']?)?\]/g;
            var am;
            while ((am = attrRe.exec(s)) !== null) {
                var ak = am[1].toLowerCase(), op = am[2], av = am[3];
                if (!(ak in node.attrs)) return false;
                if (op) {
                    var actual = String(node.attrs[ak] || '');
                    if (op === '=' && actual !== av) return false;
                    if (op === '*=' && actual.indexOf(av) < 0) return false;
                    if (op === '^=' && actual.indexOf(av) !== 0) return false;
                    if (op === '$=' && actual.slice(-av.length) !== av) return false;
                }
            }
            return true;
        }

        function queryOneSelector(roots, selector) {
            var tokens = selector.trim().replace(/\s*>\s*/g, ' > ').split(/\s+/);
            var current = roots.slice();
            var directChild = false;
            for (var t = 0; t < tokens.length; t++) {
                var tok = tokens[t];
                if (tok === '>') { directChild = true; continue; }
                var next = [];
                var collect = function(parent, shallow) {
                    for (var i = 0; i < parent.children.length; i++) {
                        var ch = parent.children[i];
                        if (ch.tag === '#text') continue;
                        if (matchesSimple(ch, tok) && next.indexOf(ch) < 0) next.push(ch);
                        if (!shallow) collect(ch, false);
                    }
                };
                for (var c = 0; c < current.length; c++) collect(current[c], directChild);
                current = next;
                directChild = false;
            }
            return current;
        }

        function querySelectorAll(roots, selector) {
            var parts = String(selector || '').split(',');
            var result = [];
            for (var i = 0; i < parts.length; i++) {
                var p = parts[i].trim();
                if (!p) continue;
                var found = queryOneSelector(roots, p);
                for (var j = 0; j < found.length; j++) {
                    if (result.indexOf(found[j]) < 0) result.push(found[j]);
                }
            }
            return result;
        }

        function makeCheerioCollection(nodes) {
            var col = {
                _nodes: nodes,
                length: nodes.length,
                find: function(sel) { return makeCheerioCollection(querySelectorAll(nodes, sel)); },
                children: function(sel) {
                    var ch = [];
                    for (var i = 0; i < nodes.length; i++) {
                        for (var j = 0; j < nodes[i].children.length; j++) {
                            var c = nodes[i].children[j];
                            if (c.tag !== '#text' && (!sel || matchesSimple(c, sel))) ch.push(c);
                        }
                    }
                    return makeCheerioCollection(ch);
                },
                parent: function() {
                    var ps = [];
                    for (var i = 0; i < nodes.length; i++) {
                        if (nodes[i].parent && ps.indexOf(nodes[i].parent) < 0) ps.push(nodes[i].parent);
                    }
                    return makeCheerioCollection(ps);
                },
                first: function() { return makeCheerioCollection(nodes.length ? [nodes[0]] : []); },
                last: function() { return makeCheerioCollection(nodes.length ? [nodes[nodes.length - 1]] : []); },
                eq: function(i) {
                    var idx = i < 0 ? nodes.length + i : i;
                    return makeCheerioCollection(nodes[idx] ? [nodes[idx]] : []);
                },
                each: function(fn) {
                    for (var i = 0; i < nodes.length; i++) {
                        if (fn.call(nodes[i], i, nodes[i]) === false) break;
                    }
                    return col;
                },
                map: function(fn) {
                    var out = [];
                    for (var i = 0; i < nodes.length; i++) {
                        var v = fn.call(nodes[i], i, nodes[i]);
                        if (v !== null && v !== undefined) out.push(v);
                    }
                    return { get: function() { return out; }, toArray: function() { return out; } };
                },
                toArray: function() { return nodes.slice(); },
                get: function(i) { return i === undefined ? nodes.slice() : nodes[i]; },
                text: function() { return nodes.map(nodeText).join(''); },
                html: function() {
                    if (!nodes.length) return '';
                    return nodes[0].children.map(nodeOuterHTML).join('');
                },
                attr: function(name) {
                    if (!nodes.length) return undefined;
                    if (name === undefined) return nodes[0].attrs;
                    return nodes[0].attrs[String(name).toLowerCase()];
                },
                data: function(name) { return col.attr('data-' + name); },
                hasClass: function(cls) {
                    if (!nodes.length) return false;
                    return (' ' + (nodes[0].attrs['class'] || '') + ' ').indexOf(' ' + cls + ' ') >= 0;
                },
                filter: function(sel) {
                    if (typeof sel === 'function') {
                        return makeCheerioCollection(nodes.filter(function(n, i) { return sel.call(n, i, n); }));
                    }
                    return makeCheerioCollection(nodes.filter(function(n) { return matchesSimple(n, sel); }));
                }
            };
            for (var i = 0; i < nodes.length; i++) col[i] = nodes[i];
            return col;
        }

        function cheerioLoad(html) {
            var root = parseHTMLToTree(html);
            var $ = function(sel, context) {
                if (!sel) return makeCheerioCollection([]);
                if (typeof sel === 'string') {
                    var ctxNodes = context ? (context._nodes || (Array.isArray(context) ? context : [context])) : [root];
                    return makeCheerioCollection(querySelectorAll(ctxNodes, sel));
                }
                if (sel._nodes) return sel;
                if (Array.isArray(sel)) return makeCheerioCollection(sel);
                return makeCheerioCollection([sel]);
            };
            $.root = function() { return makeCheerioCollection([root]); };
            $.html = function() { return nodeOuterHTML(root); };
            $.text = function() { return nodeText(root); };
            return $;
        }

        var __domDocs = {};
        var __domSeq = 1;

        // 6. Widget global API (http, html, dom, tmdb, storage)
        globalThis.Widget = {
            http: {
                get: function(url, options) {
                    return new Promise(function(resolve, reject) {
                        __hostHttpRequest("GET", String(url), null, options || {}, resolve, reject);
                    });
                },
                post: function(url, body, options) {
                    return new Promise(function(resolve, reject) {
                        __hostHttpRequest("POST", String(url), body === undefined ? null : body, options || {}, resolve, reject);
                    });
                },
                head: function(url, options) {
                    return new Promise(function(resolve, reject) {
                        __hostHttpRequest("HEAD", String(url), null, options || {}, resolve, reject);
                    });
                },
                put: function(url, body, options) {
                    return new Promise(function(resolve, reject) {
                        __hostHttpRequest("PUT", String(url), body === undefined ? null : body, options || {}, resolve, reject);
                    });
                },
                delete: function(url, options) {
                    return new Promise(function(resolve, reject) {
                        __hostHttpRequest("DELETE", String(url), null, options || {}, resolve, reject);
                    });
                },
                request: function(config) {
                    var cfg = config || {};
                    var m = String(cfg.method || "GET").toUpperCase();
                    return new Promise(function(resolve, reject) {
                        __hostHttpRequest(m, String(cfg.url || ""), cfg.data !== undefined ? cfg.data : (cfg.body || null), cfg, resolve, reject);
                    });
                }
            },
            html: {
                load: cheerioLoad
            },
            dom: {
                parse: function(html) {
                    var id = __domSeq++;
                    __domDocs[id] = parseHTMLToTree(html);
                    return id;
                },
                select: function(docId, selector) {
                    var doc = __domDocs[docId];
                    if (!doc) return [];
                    return querySelectorAll([doc], selector).map(function(n) {
                        var nid = __domSeq++;
                        __domDocs[nid] = n;
                        return nid;
                    });
                },
                text: function(nodeId) { return nodeText(__domDocs[nodeId]); },
                attr: function(nodeId, name) {
                    var n = __domDocs[nodeId];
                    return n && n.attrs ? n.attrs[String(name).toLowerCase()] : undefined;
                },
                html: function(nodeId) { return nodeOuterHTML(__domDocs[nodeId]); }
            },
            tmdb: {
                get: function(endpoint, options) {
                    var cfg = __hostTMDBConfig();
                    var base = String(cfg.base || 'https://api.themoviedb.org/3').replace(/\/$/, '');
                    var ep = String(endpoint || '');
                    if (ep.charAt(0) !== '/') ep = '/' + ep;
                    var opts = options ? Object.assign({}, options) : {};
                    var params = Object.assign({ language: 'zh-CN' }, opts.params || {});
                    var headers = Object.assign({ Accept: 'application/json' }, opts.headers || {});
                    var key = String(cfg.key || '').trim();
                    if (key) {
                        if (key.split('.').length === 3) {
                            headers['Authorization'] = 'Bearer ' + key;
                        } else {
                            params['api_key'] = key;
                        }
                    }
                    opts.params = params;
                    opts.headers = headers;
                    return Widget.http.get(base + ep, opts).then(function(res) {
                        return res.data;
                    });
                }
            },
            storage: {
                get: function(key) {
                    var val = __hostStorageGet(String(key));
                    return Promise.resolve(val === undefined ? null : val);
                },
                set: function(key, val) {
                    return Promise.resolve(__hostStorageSet(String(key), val));
                },
                remove: function(key) {
                    return Promise.resolve(__hostStorageRemove(String(key)));
                }
            }
        };

        // 7. Standard fetch() polyfill backed by Widget.http
        if (typeof globalThis.fetch === 'undefined') {
            globalThis.fetch = function(url, init) {
                var opts = init || {};
                var method = String(opts.method || 'GET').toUpperCase();
                return new Promise(function(resolve, reject) {
                    __hostHttpRequest(method, String(url), opts.body !== undefined ? opts.body : null, {
                        headers: opts.headers || {},
                        allow_redirects: opts.redirect !== 'manual'
                    }, function(res) {
                        var status = res.statusCode || 200;
                        var hdrs = res.headers || {};
                        resolve({
                            ok: status >= 200 && status < 300,
                            status: status,
                            statusText: status >= 200 && status < 300 ? 'OK' : 'Error',
                            url: res.url || String(url),
                            headers: {
                                get: function(k) { return hdrs[String(k).toLowerCase()] || hdrs[k] || null; },
                                has: function(k) { return (String(k).toLowerCase() in hdrs) || (k in hdrs); }
                            },
                            text: function() { return Promise.resolve(res.rawText !== undefined ? res.rawText : (typeof res.data === 'string' ? res.data : JSON.stringify(res.data))); },
                            json: function() { return Promise.resolve(typeof res.data === 'string' ? JSON.parse(res.data) : res.data); }
                        });
                    }, reject);
                });
            };
        }
    })();
    """#

    // MARK: - Output Normalizers

    private func parseItems(from raw: Any, plugin: CinemaPluginRecord) -> [CinemaItem] {
        let arr: [[String: Any]] = {
            if let a = raw as? [[String: Any]] { return a }
            if let d = raw as? [String: Any] {
                if let a = d["data"] as? [[String: Any]] { return a }
                if let a = d["list"] as? [[String: Any]] { return a }
                if let a = d["items"] as? [[String: Any]] { return a }
                if let a = d["results"] as? [[String: Any]] { return a }
                if let a = d["videos"] as? [[String: Any]] { return a }
            }
            return []
        }()
        return arr.compactMap { dict in
            let title = nonEmptyString(dict["title"]) ?? nonEmptyString(dict["name"]) ?? ""
            guard !title.isEmpty else { return nil }

            let rawID = nonEmptyString(dict["id"]) ?? nonEmptyString(dict["link"]) ?? UUID().uuidString
            let cover = nonEmptyString(dict["posterPath"])
                ?? nonEmptyString(dict["coverUrl"])
                ?? nonEmptyString(dict["poster"])
                ?? nonEmptyString(dict["backdropPath"])
            let backdrop = nonEmptyString(dict["backdropPath"]) ?? cover
            let desc = nonEmptyString(dict["description"]) ?? nonEmptyString(dict["overview"]) ?? ""
            let releaseDate = nonEmptyString(dict["releaseDate"]) ?? nonEmptyString(dict["year"])
            let year = releaseDate.map { String($0.prefix(4)) }
            let link = nonEmptyString(dict["link"])
            let directURL = nonEmptyString(dict["videoUrl"]) ?? nonEmptyString(dict["url"]) ?? nonEmptyString(dict["playUrl"])
            let rating = doubleValue(dict["rating"])
            let mediaTypeRaw = (nonEmptyString(dict["mediaType"]) ?? nonEmptyString(dict["type"]) ?? "").lowercased()
            let mediaType: CinemaMediaType = {
                if mediaTypeRaw.contains("tv") || mediaTypeRaw.contains("series") { return .tv }
                if mediaTypeRaw.contains("anime") { return .anime }
                if mediaTypeRaw.contains("variety") || mediaTypeRaw.contains("show") { return .variety }
                return .movie
            }()

            return CinemaItem(
                id: "plugin:\(plugin.id):\(rawID)",
                title: title,
                coverURL: cover,
                backdropURL: backdrop,
                rating: rating,
                year: year,
                mediaType: mediaType,
                overview: desc,
                originSource: .jsPlugin(pluginID: plugin.id, pluginName: plugin.name),
                pluginLink: link,
                directVideoURL: directURL
            )
        }
    }

    private func parseStreamOptions(from raw: Any, plugin: CinemaPluginRecord) -> [CinemaStreamOption] {
        var dicts: [[String: Any]] = []
        if let arr = raw as? [[String: Any]] {
            dicts = arr
        } else if let single = raw as? [String: Any] {
            if let nested = (single["streams"] as? [[String: Any]])
                ?? (single["data"] as? [[String: Any]])
                ?? (single["list"] as? [[String: Any]])
                ?? (single["items"] as? [[String: Any]])
                ?? (single["urls"] as? [[String: Any]]) {
                dicts = nested
            } else {
                dicts = [single]
            }
        }
        return dicts.enumerated().compactMap { idx, dict in
            guard let url = nonEmptyString(dict["url"])
                ?? nonEmptyString(dict["videoUrl"])
                ?? nonEmptyString(dict["playUrl"])
                ?? nonEmptyString(dict["src"]),
                  url.hasPrefix("http://") || url.hasPrefix("https://") else {
                return nil
            }
            let name = nonEmptyString(dict["name"]) ?? nonEmptyString(dict["title"]) ?? "\(plugin.name) 线路 \(idx + 1)"
            let desc = nonEmptyString(dict["description"]) ?? ""
            var headers: [String: String] = [:]
            if let h = dict["headers"] as? [String: Any] {
                for (k, v) in h { headers[k] = "\(v)" }
            }
            if let ch = dict["customHeaders"] as? [String: Any] {
                for (k, v) in ch { headers[k] = "\(v)" }
            }
            if let hh = dict["header"] as? [String: Any] {
                for (k, v) in hh { headers[k] = "\(v)" }
            }
            return CinemaStreamOption(
                name: name,
                description: desc,
                url: url,
                headers: headers,
                sourcePluginID: plugin.id,
                sourcePluginName: plugin.name
            )
        }
    }

    private func nonEmptyString(_ val: Any?) -> String? {
        if let s = val as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let n = val as? NSNumber {
            return n.stringValue
        }
        return nil
    }

    private func doubleValue(_ val: Any?) -> Double? {
        if let d = val as? Double { return d }
        if let n = val as? NSNumber { return n.doubleValue }
        if let s = val as? String { return Double(s) }
        return nil
    }

    private func intValue(_ val: Any?) -> Int? {
        if let i = val as? Int { return i }
        if let n = val as? NSNumber { return n.intValue }
        if let s = val as? String { return Int(s) }
        return nil
    }
}
