import Foundation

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
    let chapterTitle: String
    let chapterUrl: String
    let speakText: String
    let speakSpeed: Int
    let resolvedHeaderJSON: String?
    let varBag: LegadoVarBag
    let store: LegadoRuntimeStore
    let session: URLSession
    let executionTimeout: TimeInterval
    let suppressExploreRefreshBridge: Bool

    init(
        source: LegadoBookSource? = nil,
        baseUrl: String,
        keyword: String = "",
        page: Int = 1,
        book: LegadoJSBookSnapshot? = nil,
        chapterIndex: Int = 0,
        chapterTitle: String = "",
        chapterUrl: String = "",
        speakText: String = "",
        speakSpeed: Int = 10,
        resolvedHeaderJSON: String? = nil,
        varBag: LegadoVarBag = LegadoVarBag(),
        store: LegadoRuntimeStore = .shared,
        session: URLSession = LegadoNetwork.session,
        executionTimeout: TimeInterval = 30,
        suppressExploreRefreshBridge: Bool = false
    ) {
        self.source = source
        self.baseUrl = baseUrl
        self.keyword = keyword
        self.page = page
        self.book = book
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.chapterUrl = chapterUrl
        self.speakText = speakText
        self.speakSpeed = speakSpeed
        self.resolvedHeaderJSON = resolvedHeaderJSON
        self.varBag = varBag
        self.store = store
        self.session = session
        self.executionTimeout = executionTimeout
        self.suppressExploreRefreshBridge = suppressExploreRefreshBridge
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
        rawContent: String? = nil,
        config: LegadoJSContextConfig,
        parseResultAsJSON: Bool = false,
        extraPrelude: String? = nil
    ) async throws -> String {
        try await runAsync(timeout: config.executionTimeout) {
            try evaluateSync(script: script, result: result, rawContent: rawContent, config: config,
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
        rawContent: String? = nil,
        config: LegadoJSContextConfig,
        parseResultAsJSON: Bool = false,
        extraPrelude: String? = nil
    ) throws -> String {
        let session = try LegadoJSSession(config: config, extraPrelude: extraPrelude)
        return try session.evaluate(script: script, result: result, rawContent: rawContent, parseResultAsJSON: parseResultAsJSON)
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

        func evaluate(script: String, result: String, rawContent: String? = nil, parseResultAsJSON: Bool = false) throws -> String {
            try LegadoExecutor.sync(worker: worker, execution: execution) {
                try runtime.evaluate(script: script, result: result, rawContent: rawContent, parseResultAsJSON: parseResultAsJSON)
            }
        }

        func evaluate(script: String, jsonObject: Any) throws -> String {
            try LegadoExecutor.sync(worker: worker, execution: execution) {
                try runtime.evaluate(script: script, jsonObject: jsonObject)
            }
        }

        func setChapterIndex(_ index: Int) {
            try? LegadoExecutor.sync(worker: worker, execution: execution) {
                runtime.setChapterIndex(index)
            }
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
}
