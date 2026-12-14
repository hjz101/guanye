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

/// Thread-safe, sandboxed `JavaScriptCore` runtime for ForwardWidget / Rex JS video plugins.
/// Exposes ONLY `Widget.http.{get,post}`, `Widget.storage.{get,set,remove}`, `console`, `atob`/`btoa`, and `setTimeout`.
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
        installMinimalPrelude(in: ctx, pluginID: "metadata-probe")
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
                hasSearchVideos: typeof searchVideos === 'function',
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

        return CinemaPluginMetadata(
            id: resolvedID,
            title: resolvedTitle,
            description: description,
            author: author,
            version: version,
            type: type,
            modules: modules,
            hasSearchVideos: (root["hasSearchVideos"] as? Bool) ?? false,
            hasLoadDetail: (root["hasLoadDetail"] as? Bool) ?? false,
            hasLoadResource: (root["hasLoadResource"] as? Bool) ?? false
        )
    }

    // MARK: - High-Level Plugin Invocations

    func loadList(
        plugin: CinemaPluginRecord,
        functionName: String,
        params: [String: Any]
    ) async throws -> [CinemaItem] {
        let raw = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            functionName: functionName,
            argument: params,
            timeout: 25
        )
        return parseItems(from: raw, plugin: plugin)
    }

    func searchVideos(
        plugin: CinemaPluginRecord,
        keyword: String,
        page: Int = 1
    ) async throws -> [CinemaItem] {
        let params: [String: Any] = [
            "keyword": keyword,
            "query": keyword,
            "page": page
        ]
        let raw = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            functionName: "searchVideos",
            argument: params,
            timeout: 25
        )
        return parseItems(from: raw, plugin: plugin)
    }

    func loadDetail(
        plugin: CinemaPluginRecord,
        link: String,
        fallback: CinemaItem
    ) async throws -> CinemaItem {
        let raw = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            functionName: "loadDetail",
            argument: link,
            timeout: 25
        )
        guard let dict = raw as? [String: Any] else {
            return fallback
        }
        var updated = fallback
        if let title = nonEmptyString(dict["title"]) { updated.title = title }
        if let desc = nonEmptyString(dict["description"]) { updated.overview = desc }
        if let poster = nonEmptyString(dict["posterPath"]) ?? nonEmptyString(dict["coverUrl"]) ?? nonEmptyString(dict["backdropPath"]) {
            updated.coverURL = poster
        }
        if let backdrop = nonEmptyString(dict["backdropPath"]) {
            updated.backdropURL = backdrop
        }
        if let videoURL = nonEmptyString(dict["videoUrl"]) ?? nonEmptyString(dict["url"]) {
            updated.directVideoURL = videoURL
        }
        if let rawEpisodes = (dict["episodeItems"] as? [[String: Any]]) ?? (dict["episodes"] as? [[String: Any]]) {
            var eps: [CinemaEpisode] = []
            for (idx, ep) in rawEpisodes.enumerated() {
                let epTitle = nonEmptyString(ep["title"]) ?? nonEmptyString(ep["name"]) ?? "第 \(idx + 1) 集"
                let epLink = nonEmptyString(ep["link"]) ?? nonEmptyString(ep["id"])
                let epURL = nonEmptyString(ep["videoUrl"]) ?? nonEmptyString(ep["url"])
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
            "type": item.mediaType.rexTypeString,
            "mediaType": item.mediaType.rexTypeString
        ]
        if let year = item.year, !year.isEmpty {
            params["year"] = year
        }
        if let tmdbID = item.tmdbID {
            params["tmdbId"] = tmdbID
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

        let raw = try await invokeAsyncFunction(
            script: plugin.scriptContent,
            pluginID: plugin.id,
            functionName: "loadResource",
            argument: params,
            timeout: 30
        )
        return parseStreamOptions(from: raw, plugin: plugin)
    }

    // MARK: - Core Async JS Execution Engine

    private func invokeAsyncFunction(
        script: String,
        pluginID: String,
        functionName: String,
        argument: Any,
        timeout: TimeInterval
    ) async throws -> Any {
        if Self.looksLikeCloudflareWorker(script) {
            throw ForwardWidgetError.cloudflareWorkerScript
        }

        let argJSON: String
        if let str = argument as? String {
            let encoded = try JSONSerialization.data(withJSONObject: [str])
            let arrStr = String(data: encoded, encoding: .utf8) ?? "[\"\"]"
            argJSON = String(arrStr.dropFirst().dropLast())
        } else if JSONSerialization.isValidJSONObject(argument) {
            let encoded = try JSONSerialization.data(withJSONObject: argument)
            argJSON = String(data: encoded, encoding: .utf8) ?? "{}"
        } else {
            argJSON = "{}"
        }

        return try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.novelreader.cinema.js.\(UUID().uuidString)")
            let lock = NSLock()
            var finished = false
            var retainedContext: JSContext?
            var retainedVM: JSVirtualMachine?

            func finish(_ result: Result<Any, Error>) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                // Release JS objects on the worker queue after completion
                queue.async {
                    retainedContext = nil
                    retainedVM = nil
                }
                continuation.resume(with: result)
            }

            let timeoutItem = DispatchWorkItem {
                finish(.failure(ForwardWidgetError.timeout))
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

            queue.async {
                guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
                    timeoutItem.cancel()
                    finish(.failure(ForwardWidgetError.invalidScript("无法创建 JS 运行环境")))
                    return
                }
                retainedVM = vm
                retainedContext = ctx

                ctx.exceptionHandler = { _, exception in
                    let msg = exception?.toString() ?? "未知 JS 异常"
                    timeoutItem.cancel()
                    finish(.failure(ForwardWidgetError.executionFailed(msg)))
                }

                self.installFullBridge(
                    in: ctx,
                    queue: queue,
                    pluginID: pluginID,
                    isCancelled: {
                        lock.lock()
                        defer { lock.unlock() }
                        return finished
                    }
                )

                // Host completion callbacks
                let resolveBlock: @convention(block) (String) -> Void = { jsonPayload in
                    timeoutItem.cancel()
                    guard let data = jsonPayload.data(using: .utf8),
                          let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                        finish(.success(jsonPayload))
                        return
                    }
                    finish(.success(parsed))
                }
                let rejectBlock: @convention(block) (String) -> Void = { errMsg in
                    timeoutItem.cancel()
                    finish(.failure(ForwardWidgetError.executionFailed(errMsg)))
                }
                ctx.setObject(resolveBlock, forKeyedSubscript: "__hostResolve" as NSString)
                ctx.setObject(rejectBlock, forKeyedSubscript: "__hostReject" as NSString)

                ctx.evaluateScript(script)

                let invokeHarness = """
                (function() {
                    try {
                        var fn = (typeof \(functionName) === 'function') ? \(functionName) : null;
                        if (!fn) {
                            __hostReject("__MISSING_FN__:\(functionName)");
                            return;
                        }
                        var arg = \(argJSON);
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

    private func installMinimalPrelude(in ctx: JSContext, pluginID: String) {
        let prelude = """
        var console = { log: function(){}, warn: function(){}, error: function(){}, info: function(){} };
        var Widget = {
            http: {
                get: function() { return Promise.resolve({ statusCode: 200, headers: {}, data: "" }); },
                post: function() { return Promise.resolve({ statusCode: 200, headers: {}, data: "" }); }
            },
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

        // 1. Storage host bindings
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

        // 2. Base64 helpers (atob / btoa)
        let btoaBlock: @convention(block) (String) -> String = { input in
            Data(input.utf8).base64EncodedString()
        }
        let atobBlock: @convention(block) (String) -> String = { input in
            guard let data = Data(base64Encoded: input) else { return "" }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        }
        ctx.setObject(btoaBlock, forKeyedSubscript: "btoa" as NSString)
        ctx.setObject(atobBlock, forKeyedSubscript: "atob" as NSString)

        // 3. setTimeout support on the JS worker queue
        let setTimeoutBlock: @convention(block) (JSValue, Double) -> Int = { callback, delayMs in
            let safeDelay = max(0, min(delayMs, 20_000)) / 1000.0
            let token = Int.random(in: 1...Int.max)
            queue.asyncAfter(deadline: .now() + safeDelay) {
                guard !isCancelled() else { return }
                _ = callback.call(withArguments: [])
            }
            return token
        }
        ctx.setObject(setTimeoutBlock, forKeyedSubscript: "setTimeout" as NSString)
        ctx.evaluateScript("function clearTimeout() {}")

        // 4. Async HTTP host binding
        let httpRequestBlock: @convention(block) (String, String, JSValue, JSValue, JSValue, JSValue) -> Void = {
            [weak self] method, urlString, bodyVal, optionsVal, resolveFn, rejectFn in
            guard let self else { return }
            guard let url = URL(string: urlString) else {
                queue.async {
                    guard !isCancelled() else { return }
                    _ = rejectFn.call(withArguments: ["Invalid URL: \(urlString)"])
                }
                return
            }

            let options = optionsVal.toDictionary() as? [String: Any] ?? [:]
            let headers = options["headers"] as? [String: Any] ?? [:]
            let base64Data = (options["base64Data"] as? Bool) ?? false
            let allowRedirects = (options["allow_redirects"] as? Bool) ?? (options["allowRedirects"] as? Bool) ?? true

            var req = URLRequest(url: url)
            req.httpMethod = method.uppercased()
            req.timeoutInterval = (options["timeout"] as? TimeInterval) ?? 16

            var hasUserAgent = false
            for (k, v) in headers {
                let valStr = "\(v)"
                req.setValue(valStr, forHTTPHeaderField: k)
                if k.lowercased() == "user-agent" { hasUserAgent = true }
            }
            if !hasUserAgent {
                req.setValue(
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                    forHTTPHeaderField: "User-Agent"
                )
            }

            if method.uppercased() != "GET", !bodyVal.isUndefined, !bodyVal.isNull {
                if bodyVal.isString, let bodyStr = bodyVal.toString() {
                    req.httpBody = bodyStr.data(using: .utf8)
                } else if let obj = bodyVal.toObject(), JSONSerialization.isValidJSONObject(obj),
                          let data = try? JSONSerialization.data(withJSONObject: obj) {
                    req.httpBody = data
                    if req.value(forHTTPHeaderField: "Content-Type") == nil {
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    }
                }
            }

            let session = allowRedirects ? self.defaultSession : self.noRedirectSession
            let task = session.dataTask(with: req) { data, response, error in
                queue.async {
                    guard !isCancelled() else { return }
                    if let error {
                        _ = rejectFn.call(withArguments: [error.localizedDescription])
                        return
                    }
                    let httpResp = response as? HTTPURLResponse
                    let statusCode = httpResp?.statusCode ?? 200
                    var respHeaders: [String: String] = [:]
                    if let allHeaders = httpResp?.allHeaderFields {
                        for (k, v) in allHeaders {
                            let ks = "\(k)"
                            let vs = "\(v)"
                            respHeaders[ks] = vs
                            respHeaders[ks.lowercased()] = vs
                        }
                    }

                    let payloadData = data ?? Data()
                    let bodyString: String
                    if base64Data {
                        bodyString = payloadData.base64EncodedString()
                    } else {
                        bodyString = String(data: payloadData, encoding: .utf8)
                            ?? String(data: payloadData, encoding: .isoLatin1)
                            ?? ""
                    }

                    let resultDict: [String: Any] = [
                        "statusCode": statusCode,
                        "status": statusCode,
                        "headers": respHeaders,
                        "data": bodyString
                    ]
                    _ = resolveFn.call(withArguments: [resultDict])
                }
            }
            task.resume()
        }
        ctx.setObject(httpRequestBlock, forKeyedSubscript: "__hostHttpRequest" as NSString)

        let bridgeJS = """
        var console = {
            log: function() {},
            warn: function() {},
            error: function() {},
            info: function() {}
        };
        var Widget = {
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
        """
        ctx.evaluateScript(bridgeJS)
    }

    // MARK: - Output Normalizers

    private func parseItems(from raw: Any, plugin: CinemaPluginRecord) -> [CinemaItem] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { dict in
            let title = nonEmptyString(dict["title"]) ?? nonEmptyString(dict["name"]) ?? ""
            guard !title.isEmpty else { return nil }

            let rawID = nonEmptyString(dict["id"]) ?? nonEmptyString(dict["link"]) ?? UUID().uuidString
            let cover = nonEmptyString(dict["posterPath"])
                ?? nonEmptyString(dict["coverUrl"])
                ?? nonEmptyString(dict["backdropPath"])
            let backdrop = nonEmptyString(dict["backdropPath"]) ?? cover
            let desc = nonEmptyString(dict["description"]) ?? ""
            let releaseDate = nonEmptyString(dict["releaseDate"]) ?? nonEmptyString(dict["year"])
            let year = releaseDate.map { String($0.prefix(4)) }
            let link = nonEmptyString(dict["link"])
            let directURL = nonEmptyString(dict["videoUrl"]) ?? nonEmptyString(dict["url"])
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
            dicts = [single]
        }
        return dicts.enumerated().compactMap { idx, dict in
            guard let url = nonEmptyString(dict["url"]) ?? nonEmptyString(dict["videoUrl"]),
                  url.hasPrefix("http://") || url.hasPrefix("https://") else {
                return nil
            }
            let name = nonEmptyString(dict["name"]) ?? "\(plugin.name) 线路 \(idx + 1)"
            let desc = nonEmptyString(dict["description"]) ?? ""
            var headers: [String: String] = [:]
            if let h = dict["headers"] as? [String: Any] {
                for (k, v) in h { headers[k] = "\(v)" }
            }
            if let ch = dict["customHeaders"] as? [String: Any] {
                for (k, v) in ch { headers[k] = "\(v)" }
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
