import Darwin
import Foundation
import Network
import Observation
import UIKit

/// Live operation record displayed inside `ThemeLiveBridgeView`.
struct ThemeLiveBridgeEvent: Identifiable, Sendable, Equatable {
    let id = UUID()
    let timestamp: Date
    let action: String
    let detail: String
    let isError: Bool
}

/// Authenticated LAN HTTP bridge for real-time AI theme authoring via MCP.
/// Security boundaries:
/// - Opt-in only; off by default; stops immediately when user toggles off.
/// - Requires a freshly generated 6-digit session token (`Authorization: Bearer <token>` or `?token=...`).
/// - Rejects non-local Host headers (anti-DNS-rebinding) and caps payloads at 16 MB.
final class ThemeLiveBridgeServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let queryItems: [String: String]
        let body: Data
    }

    struct Response: Sendable {
        let statusLine: String
        let contentType: String
        let body: Data

        static func json(_ object: [String: Any], status: String = "200 OK") -> Response {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
            return Response(statusLine: status, contentType: "application/json; charset=utf-8", body: data)
        }

        static func error(_ message: String, status: String = "400 Bad Request") -> Response {
            json(["ok": false, "error": message], status: status)
        }
    }

    typealias RequestHandler = @Sendable (Request) async -> Response

    private let queue = DispatchQueue(label: "com.novelreader.theme.livebridge", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private var listener: NWListener?
    private let handler: RequestHandler
    private let maxHeaderBytes = 16 * 1024
    private let maxBodyBytes = 16 * 1024 * 1024
    private let maxFailedAuthAttempts = 5
    private var failedAuthAttempts = 0
    private let maxConcurrentConnections = 8
    private let connectionTimeout: TimeInterval = 25

    private var sessionToken = ""
    private var port: UInt16 = 0
    private var advertisedHost = "127.0.0.1"
    private var generation = UUID()
    private var connections: [ObjectIdentifier: ConnectionState] = [:]

    private struct ParsedHeader {
        let method: String
        let target: String
        let fields: [String: String]
        let contentLength: Int
    }

    private final class ConnectionState: @unchecked Sendable {
        let connection: NWConnection
        var headerData = Data()
        var bodyData = Data()
        var header: ParsedHeader?
        var handled = false
        var timeout: DispatchWorkItem?
        init(_ connection: NWConnection) { self.connection = connection }
    }

    init(handler: @escaping RequestHandler) {
        self.handler = handler
        queue.setSpecific(key: queueKey, value: true)
    }

    private func onQueue<T>(_ action: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return action() }
        return queue.sync(execute: action)
    }

    var token: String { onQueue { sessionToken } }
    var boundPort: UInt16 { onQueue { port } }

    func start(preferredPort: UInt16 = 8765, onReady: @escaping @Sendable (Result<(url: String, token: String), Error>) -> Void) {
        onQueue {
            stopOnQueue()
            failedAuthAttempts = 0
            sessionToken = String(format: "%06d", Int.random(in: 100_000...999_999))
            advertisedHost = Self.localWiFiIPv4Address() ?? "127.0.0.1"
            listen(preferredPort: preferredPort, session: generation, onReady: onReady)
        }
    }

    func stop() {
        onQueue { stopOnQueue() }
    }

    private func stopOnQueue() {
        generation = UUID()
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        port = 0
        for state in Array(connections.values) {
            finish(state.connection)
        }
    }

    private func listen(
        preferredPort: UInt16,
        session: UUID,
        onReady: @escaping @Sendable (Result<(url: String, token: String), Error>) -> Void
    ) {
        do {
            let nwPort: NWEndpoint.Port = preferredPort == 0 ? .any : (NWEndpoint.Port(rawValue: preferredPort) ?? .any)
            let created = try NWListener(using: .tcp, on: nwPort)
            listener = created
            created.stateUpdateHandler = { [weak self, weak created] state in
                guard let self, let created, self.generation == session, self.listener === created else { return }
                switch state {
                case .ready:
                    guard self.port == 0 else { return }
                    self.port = created.port?.rawValue ?? 0
                    let endpoint = "http://\(self.advertisedHost):\(self.port)"
                    onReady(.success((endpoint, self.sessionToken)))
                case .failed(let error):
                    created.stateUpdateHandler = nil
                    created.cancel()
                    self.listener = nil
                    if preferredPort != 0, self.port == 0 {
                        self.listen(preferredPort: 0, session: session, onReady: onReady)
                    } else if self.port == 0 {
                        onReady(.failure(error))
                    }
                default:
                    break
                }
            }
            created.newConnectionHandler = { [weak self] connection in
                guard let self, self.generation == session else { connection.cancel(); return }
                self.handleConnection(connection)
            }
            created.start(queue: queue)
        } catch {
            if preferredPort != 0 {
                listen(preferredPort: 0, session: session, onReady: onReady)
            } else {
                onReady(.failure(error))
            }
        }
    }

    private func finish(_ connection: NWConnection) {
        guard let state = connections.removeValue(forKey: ObjectIdentifier(connection)) else { return }
        state.timeout?.cancel()
        state.headerData.removeAll()
        state.bodyData.removeAll()
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func resetTimeout(for state: ConnectionState) {
        state.timeout?.cancel()
        let connection = state.connection
        let item = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.finish(connection)
        }
        state.timeout = item
        queue.asyncAfter(deadline: .now() + connectionTimeout, execute: item)
    }

    private func handleConnection(_ connection: NWConnection) {
        guard connections.count < maxConcurrentConnections else { connection.cancel(); return }
        let state = ConnectionState(connection)
        connections[ObjectIdentifier(connection)] = state
        connection.stateUpdateHandler = { [weak self, weak connection] connState in
            guard let self, let connection else { return }
            if case .failed = connState { self.finish(connection) }
            else if case .cancelled = connState { self.finish(connection) }
        }
        resetTimeout(for: state)
        connection.start(queue: queue)
        receiveNext(state)
    }

    private func receiveNext(_ state: ConnectionState) {
        let connection = state.connection
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] chunk, _, complete, error in
            guard let self, self.connections[ObjectIdentifier(connection)] === state, !state.handled else { return }
            if chunk != nil { self.resetTimeout(for: state) }

            if state.header == nil {
                if let chunk { state.headerData.append(chunk) }
                if let sep = state.headerData.range(of: Data("\r\n\r\n".utf8)) {
                    guard sep.upperBound <= self.maxHeaderBytes else {
                        self.send(Response.error("请求头过大", status: "431 Request Header Fields Too Large"), on: state)
                        return
                    }
                    guard let headerText = String(data: state.headerData[..<sep.lowerBound], encoding: .utf8),
                          let parsed = Self.parseHTTPHeader(headerText) else {
                        self.send(Response.error("无效 HTTP 请求", status: "400 Bad Request"), on: state)
                        return
                    }
                    guard parsed.fields["origin"] == nil else {
                        self.send(Response.error("禁止浏览器跨域访问", status: "403 Forbidden"), on: state)
                        return
                    }
                    guard self.isAuthorized(parsed) else {
                        self.failedAuthAttempts += 1
                        let lockedOut = self.failedAuthAttempts >= self.maxFailedAuthAttempts
                        self.send(
                            Response.error(lockedOut ? "错误次数过多，联调服务已自动关闭" : "配对码无效或缺失", status: "401 Unauthorized"),
                            on: state
                        )
                        if lockedOut {
                            self.stopOnQueue()
                        }
                        return
                    }
                    self.failedAuthAttempts = 0
                    guard self.isAllowedHost(parsed.fields["host"]) else {
                        self.send(Response.error("禁止的 Host", status: "403 Forbidden"), on: state)
                        return
                    }
                    guard parsed.contentLength >= 0, parsed.contentLength <= self.maxBodyBytes else {
                        self.send(Response.error("请求体超过 16MB 限制", status: "413 Payload Too Large"), on: state)
                        return
                    }
                    state.header = parsed
                    let remainder = Data(state.headerData[sep.upperBound...])
                    state.headerData.removeAll()
                    if !remainder.isEmpty {
                        guard remainder.count <= parsed.contentLength else {
                            self.send(Response.error("请求体超出 Content-Length", status: "400 Bad Request"), on: state)
                            return
                        }
                        state.bodyData.append(remainder)
                    }
                } else if state.headerData.count >= self.maxHeaderBytes {
                    self.send(Response.error("请求头过大", status: "431 Request Header Fields Too Large"), on: state)
                    return
                }
            } else if let chunk, !chunk.isEmpty, let header = state.header {
                guard state.bodyData.count + chunk.count <= header.contentLength else {
                    self.send(Response.error("请求体超出 Content-Length", status: "400 Bad Request"), on: state)
                    return
                }
                state.bodyData.append(chunk)
            }

            if let header = state.header, state.bodyData.count == header.contentLength {
                state.handled = true
                let comps = URLComponents(string: header.target)
                let path = comps?.path ?? header.target
                var queryMap: [String: String] = [:]
                for item in comps?.queryItems ?? [] {
                    queryMap[item.name] = item.value ?? ""
                }
                let req = Request(method: header.method, path: path, queryItems: queryMap, body: state.bodyData)
                let handler = self.handler
                Task { [weak self] in
                    let response = await handler(req)
                    guard let strongSelf = self else { return }
                    strongSelf.queue.async {
                        guard strongSelf.connections[ObjectIdentifier(connection)] === state else { return }
                        strongSelf.send(response, on: state)
                    }
                }
                return
            }

            if error != nil || complete {
                self.finish(connection)
            } else {
                self.receiveNext(state)
            }
        }
    }

    private func send(_ response: Response, on state: ConnectionState) {
        state.handled = true
        let head = "HTTP/1.1 \(response.statusLine)\r\nContent-Type: \(response.contentType)\r\nContent-Length: \(response.body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(response.body)
        let connection = state.connection
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.queue.async { strongSelf.finish(connection) }
        })
    }

    private func isAuthorized(_ header: ParsedHeader) -> Bool {
        guard !sessionToken.isEmpty else { return false }
        if let auth = header.fields["authorization"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           auth.lowercased().hasPrefix("bearer ") {
            let candidate = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.constantTimeEquals(candidate, sessionToken) { return true }
        }
        if let comps = URLComponents(string: header.target),
           let qToken = comps.queryItems?.first(where: { $0.name == "token" || $0.name == "t" })?.value {
            return Self.constantTimeEquals(qToken, sessionToken)
        }
        return false
    }

    private func isAllowedHost(_ rawHost: String?) -> Bool {
        guard let rawHost = rawHost?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawHost.isEmpty else {
            return false
        }
        let hostOnly = rawHost.split(separator: ":").first.map(String.init) ?? rawHost
        let allowed: Set<String> = [advertisedHost.lowercased(), "127.0.0.1", "localhost"]
        return allowed.contains(hostOnly)
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count, !ab.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count { diff |= ab[i] ^ bb[i] }
        return diff == 0
    }

    private static func parseHTTPHeader(_ raw: String) -> ParsedHeader? {
        let lines = raw.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            fields[key] = val
        }
        let contentLength = Int(fields["content-length"] ?? "0") ?? -1
        return ParsedHeader(method: method, target: target, fields: fields, contentLength: contentLength)
    }

    static func localWiFiIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
                continue
            }
            let ip = String(cString: host)
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0" { return ip }
            if name == "en1", fallback == nil { fallback = ip }
        }
        return fallback
    }
}

// MARK: - App-Wide Live Bridge Coordinator

/// Holds the active LAN theme bridge session so users can leave `ThemeLiveBridgeView` and browse
/// Bookshelf / Book Detail / Reader while watching AI live patches update in real time.
@Observable
@MainActor
final class ThemeLiveBridgeCoordinator {
    static let shared = ThemeLiveBridgeCoordinator()

    private(set) var isRunning = false
    private(set) var endpointURL: String = ""
    private(set) var pairingToken: String = ""
    private(set) var lastError: String?
    private(set) var events: [ThemeLiveBridgeEvent] = []

    @ObservationIgnored private var server: ThemeLiveBridgeServer?
    @ObservationIgnored private weak var boundThemeManager: ThemeManager?

    private init() {}

    func start(themeManager: ThemeManager = .shared, preferredPort: UInt16 = 8765) {
        stop()
        lastError = nil
        boundThemeManager = themeManager
        let srv = ThemeLiveBridgeServer { [weak self] request in
            await MainActor.run {
                guard let self else {
                    return ThemeLiveBridgeServer.Response.error("服务已关闭", status: "503 Service Unavailable")
                }
                return self.handle(request, themeManager: self.boundThemeManager ?? .shared)
            }
        }
        server = srv
        srv.start(preferredPort: preferredPort) { [weak self] result in
            Task { @MainActor in
                guard let self, self.server === srv else { return }
                switch result {
                case .success(let info):
                    self.endpointURL = info.url
                    self.pairingToken = info.token
                    self.isRunning = true
                    self.appendEvent(action: "服务已启动", detail: info.url, isError: false)
                case .failure(let error):
                    self.isRunning = false
                    self.lastError = "启动失败：\(error.localizedDescription)"
                    self.appendEvent(action: "启动失败", detail: error.localizedDescription, isError: true)
                }
            }
        }
    }

    func stop() {
        server?.stop()
        server = nil
        if isRunning {
            appendEvent(action: "服务已关闭", detail: "局域网联调已断开", isError: false)
        }
        isRunning = false
        endpointURL = ""
        pairingToken = ""
    }

    private func appendEvent(action: String, detail: String, isError: Bool) {
        events.insert(ThemeLiveBridgeEvent(timestamp: .now, action: action, detail: detail, isError: isError), at: 0)
        if events.count > 24 {
            events.removeLast(events.count - 24)
        }
    }

    // MARK: - HTTP Request Dispatcher (Also Directly Testable)

    func handle(_ request: ThemeLiveBridgeServer.Request, themeManager: ThemeManager) -> ThemeLiveBridgeServer.Response {
        switch (request.method, request.path) {
        case ("GET", "/api/ping"):
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.5"
            return .json([
                "ok": true,
                "app": "观页",
                "version": version,
                "appearanceMode": themeManager.appearanceMode.rawValue,
                "activePackID": themeManager.activePack.id,
                "activePackName": themeManager.activePack.name
            ])

        case ("GET", "/api/theme/current"):
            guard let packObj = Self.encodeToJSONObject(themeManager.activePack) else {
                return .error("主题序列化失败", status: "500 Internal Server Error")
            }
            return .json([
                "ok": true,
                "appearanceMode": themeManager.appearanceMode.rawValue,
                "pack": packObj,
                "customPackIDs": themeManager.customPacks.map(\.id)
            ])

        case ("GET", "/api/theme/asset"):
            guard let rawName = request.queryItems["name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawName.isEmpty else {
                return .error("缺少 name 参数")
            }
            let safeName = URL(fileURLWithPath: rawName).lastPathComponent
            guard let fileURL = themeManager.assetStore.fileURL(for: safeName),
                  let data = try? Data(contentsOf: fileURL) else {
                return .error("未找到素材 \(safeName)", status: "404 Not Found")
            }
            let ext = fileURL.pathExtension.lowercased()
            let mime = (ext == "png") ? "image/png" : (ext == "webp" ? "image/webp" : "image/jpeg")
            return ThemeLiveBridgeServer.Response(statusLine: "200 OK", contentType: mime, body: data)

        case ("POST", "/api/theme/apply"):
            return handleApply(body: request.body, themeManager: themeManager)

        case ("POST", "/api/theme/asset"):
            return handleUploadAsset(body: request.body, themeManager: themeManager)

        case ("POST", "/api/theme/appearance"):
            return handleAppearance(body: request.body, themeManager: themeManager)

        case ("POST", "/api/theme/save"):
            return handleSave(body: request.body, themeManager: themeManager)

        default:
            return .error("未知路由：\(request.method) \(request.path)", status: "404 Not Found")
        }
    }

    private func ensureEditablePack(in themeManager: ThemeManager, preferredName: String? = nil) throws -> ThemePack {
        let active = themeManager.activePack
        if !active.isBuiltIn { return active }
        let name = (preferredName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? preferredName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "\(active.name) · AI 联调"
        return try themeManager.duplicatePack(active, name: name, activateGlobal: true)
    }

    private func handleApply(body: Data, themeManager: ThemeManager) -> ThemeLiveBridgeServer.Response {
        guard let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return .error("请求体必须是 JSON 对象")
        }
        let requestedName = payload["name"] as? String
        let activate = (payload["activate"] as? Bool) ?? true

        do {
            var basePack: ThemePack
            if let fullPackDict = payload["pack"] as? [String: Any] {
                var mutable = fullPackDict
                let existingCustom = !themeManager.activePack.isBuiltIn ? themeManager.activePack : nil
                let targetID = (mutable["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if targetID == nil || targetID!.isEmpty || themeManager.allPacks.contains(where: { $0.id == targetID && $0.isBuiltIn }) {
                    mutable["id"] = existingCustom?.id ?? "live-ai-\(UUID().uuidString.prefix(8).lowercased())"
                }
                mutable["isBuiltIn"] = false
                if let requestedName, !requestedName.isEmpty { mutable["name"] = requestedName }
                let data = try JSONSerialization.data(withJSONObject: mutable)
                basePack = try JSONDecoder().decode(ThemePack.self, from: data)
            } else if let patchDict = payload["patch"] as? [String: Any] {
                let editable = try ensureEditablePack(in: themeManager, preferredName: requestedName)
                guard var baseObj = Self.encodeToJSONObject(editable) else {
                    return .error("当前主题编码失败", status: "500 Internal Server Error")
                }
                baseObj = Self.deepMerge(base: baseObj, patch: patchDict)
                baseObj["id"] = editable.id
                baseObj["isBuiltIn"] = false
                if let requestedName, !requestedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    baseObj["name"] = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let mergedData = try JSONSerialization.data(withJSONObject: baseObj)
                basePack = try JSONDecoder().decode(ThemePack.self, from: mergedData)
            } else {
                return .error("请提供 pack 或 patch 字段")
            }

            guard themeManager.updatePack(basePack, pruneOrphans: false) else {
                return .error("主题持久化失败", status: "500 Internal Server Error")
            }
            if activate {
                themeManager.selectPack(basePack.id)
            }
            appendEvent(action: "实时应用主题", detail: "「\(basePack.name)」", isError: false)
            return .json([
                "ok": true,
                "packID": basePack.id,
                "packName": basePack.name,
                "appearanceMode": themeManager.appearanceMode.rawValue
            ])
        } catch {
            appendEvent(action: "应用失败", detail: error.localizedDescription, isError: true)
            return .error("主题解析失败：\(error.localizedDescription)")
        }
    }

    private func handleUploadAsset(body: Data, themeManager: ThemeManager) -> ThemeLiveBridgeServer.Response {
        guard let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let slot = (payload["slot"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !slot.isEmpty,
              let b64 = payload["dataBase64"] as? String,
              let rawData = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
              !rawData.isEmpty else {
            return .error("缺少有效 slot 或 dataBase64 图片数据")
        }
        guard rawData.count <= 12 * 1024 * 1024 else {
            return .error("单张素材不能超过 12MB", status: "413 Payload Too Large")
        }
        guard UIImage(data: rawData) != nil else {
            return .error("无法解码为有效图片（仅支持 PNG/JPG/WebP）")
        }
        let ext: String = {
            if let name = payload["filename"] as? String {
                let candidate = URL(fileURLWithPath: name).pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "webp"].contains(candidate) { return candidate }
            }
            return rawData.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "png" : "jpg"
        }()

        do {
            var editable = try ensureEditablePack(in: themeManager)
            let savedName = try themeManager.assetStore.saveRawAssetData(rawData, preferredExtension: ext)
            switch slot {
            case "chrome_bg", "global_light":
                editable.chrome.backgroundImageFilename = savedName
            case "chrome_dark_bg", "global_dark":
                editable.chrome.darkBackgroundImageFilename = savedName
            case "reader_bg", "reader_light":
                editable.readerPaper.backgroundImageFilename = savedName
            case "reader_dark_bg", "reader_dark":
                editable.readerPaper.darkBackgroundImageFilename = savedName
            case "settings_card_bg", "theme_tile_cover":
                editable.chrome.settingsCard.backgroundImageFilename = savedName
            default:
                if slot.hasPrefix("icon:") {
                    let iconKey = String(slot.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !iconKey.isEmpty else { return .error("图标槽位名称为空") }
                    var override = editable.iconOverrides[iconKey] ?? ThemeIconOverride()
                    override.imageFilename = savedName
                    editable.iconOverrides[iconKey] = override
                } else {
                    return .error("不支持的素材槽位：\(slot)")
                }
            }

            guard themeManager.updatePack(editable, pruneOrphans: false) else {
                return .error("绑定素材失败", status: "500 Internal Server Error")
            }
            themeManager.selectPack(editable.id)
            themeManager.prewarmActiveWallpapers()
            themeManager.bumpAssetLibraryRevision()
            appendEvent(action: "上传素材", detail: "\(slot) → \(savedName)", isError: false)
            return .json([
                "ok": true,
                "slot": slot,
                "filename": savedName,
                "packID": editable.id
            ])
        } catch {
            appendEvent(action: "素材上传失败", detail: error.localizedDescription, isError: true)
            return .error("素材保存失败：\(error.localizedDescription)")
        }
    }

    private func handleAppearance(body: Data, themeManager: ThemeManager) -> ThemeLiveBridgeServer.Response {
        guard let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let modeRaw = (payload["mode"] as? String)?.lowercased() else {
            return .error("缺少 mode 参数（light / dark / system）")
        }
        let targetMode: AppAppearanceMode
        switch modeRaw {
        case "light": targetMode = .light
        case "dark": targetMode = .dark
        case "system": targetMode = .system
        default: return .error("无效模式：\(modeRaw)")
        }
        themeManager.appearanceMode = targetMode
        appendEvent(action: "切换外观模式", detail: targetMode.shortName, isError: false)
        return .json(["ok": true, "appearanceMode": targetMode.rawValue])
    }

    private func handleSave(body: Data, themeManager: ThemeManager) -> ThemeLiveBridgeServer.Response {
        let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        do {
            var editable = try ensureEditablePack(in: themeManager, preferredName: payload["name"] as? String)
            if let name = (payload["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                editable.name = name
            }
            if let tagline = ((payload["tagline"] as? String) ?? (payload["author"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines), !tagline.isEmpty {
                editable.tagline = tagline
            }
            guard themeManager.updatePack(editable, pruneOrphans: true) else {
                return .error("保存主题失败", status: "500 Internal Server Error")
            }
            themeManager.flushPendingPackPersistence()
            themeManager.selectPack(editable.id)
            appendEvent(action: "保存主题", detail: "「\(editable.name)」已定稿", isError: false)
            return .json(["ok": true, "packID": editable.id, "packName": editable.name])
        } catch {
            appendEvent(action: "保存失败", detail: error.localizedDescription, isError: true)
            return .error("保存失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Recursive JSON Merge

    static func deepMerge(base: [String: Any], patch: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in patch {
            if value is NSNull {
                result.removeValue(forKey: key)
            } else if let patchDict = value as? [String: Any],
                      let baseDict = result[key] as? [String: Any] {
                result[key] = deepMerge(base: baseDict, patch: patchDict)
            } else {
                result[key] = value
            }
        }
        return result
    }

    private static func encodeToJSONObject<T: Encodable>(_ value: T) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(value),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}
