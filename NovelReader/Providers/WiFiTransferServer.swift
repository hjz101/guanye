import Darwin
import Foundation
import Network

struct WiFiUploadedFile: Sendable {
    let fileName: String
    let tempFileURL: URL
    let byteCount: Int
}

/// One authenticated HTTP request per connection. All listener/connection state belongs to queue.
final class WiFiTransferServer: @unchecked Sendable {
    typealias UploadHandler = @Sendable (WiFiUploadedFile) async -> Result<String, Error>

    private let queue = DispatchQueue(label: "com.novelreader.wifi.server", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private var listener: NWListener?
    private let uploadHandler: UploadHandler
    private let maxUploadBytes = 512 * 1024 * 1024
    private let maxHeaderBytes = 16 * 1024
    private let maxConcurrentConnections = 8
    private let maxPendingUploads = 2
    private let connectionTimeout: TimeInterval = 30
    private let maxConnectionLifetime: TimeInterval = 300
    private var accessToken = ""
    private var port: UInt16 = 0
    private var advertisedHost = "127.0.0.1"
    private var generation = UUID()
    private var connections: [ObjectIdentifier: RequestBuffer] = [:]
    private var pendingUploadsCount = 0
    /// 上传处理串行执行（仅在 queue 上读写）：并发上传同一本有声书时，序号预留与 sessionAudioBook 判断不会交错。
    private var uploadTail: Task<Void, Never>?

    struct Header {
        let method: String
        let target: String
        let fields: [String: String]
        let contentLength: Int
    }

    private final class RequestBuffer: @unchecked Sendable {
        let connection: NWConnection
        var data = Data()
        var header: Header?
        var handled = false
        var timeout: DispatchWorkItem?
        var wallClockDeadline: DispatchWorkItem?
        var tempDir: URL?
        var tempURL: URL?
        var safeFileName: String?
        var fileHandle: FileHandle?
        var bodyBytesReceived = 0
        init(_ connection: NWConnection) { self.connection = connection }

        func closeAndCleanupTempFile() {
            try? fileHandle?.close()
            fileHandle = nil
            if let dir = tempDir {
                try? FileManager.default.removeItem(at: dir)
                tempDir = nil
                tempURL = nil
            }
        }
    }

    init(uploadHandler: @escaping UploadHandler) {
        self.uploadHandler = uploadHandler
        queue.setSpecific(key: queueKey, value: true)
    }

    private func onQueue<T>(_ action: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return action() }
        return queue.sync(execute: action)
    }

    var token: String { onQueue { accessToken } }
    var boundPort: UInt16 { onQueue { port } }

    func start(preferredPort: UInt16 = 8080, onReady: @escaping @Sendable (Result<String, Error>) -> Void) {
        onQueue {
            stopOnQueue()
            accessToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            advertisedHost = Self.localWiFiIPv4Address() ?? "127.0.0.1"
            listen(preferredPort: preferredPort, session: generation, onReady: onReady)
        }
    }

    static func makeLANParameters(advertisedHost: String, port: NWEndpoint.Port) -> NWParameters {
        let params = NWParameters.tcp
        params.prohibitedInterfaceTypes = [.cellular]
        if advertisedHost == "127.0.0.1" {
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        }
        return params
    }

    private func listen(preferredPort: UInt16, session: UUID,
                        onReady: @escaping @Sendable (Result<String, Error>) -> Void) {
        do {
            let nwPort: NWEndpoint.Port = preferredPort == 0 ? .any : NWEndpoint.Port(rawValue: preferredPort)!
            let params = Self.makeLANParameters(advertisedHost: advertisedHost, port: nwPort)
            let created = try NWListener(using: params, on: nwPort)
            listener = created
            created.stateUpdateHandler = { [weak self, weak created] state in
                guard let self, let created, self.generation == session, self.listener === created else { return }
                switch state {
                case .ready:
                    guard self.port == 0 else { return }
                    self.port = created.port?.rawValue ?? 0
                    onReady(.success("http://\(self.advertisedHost):\(self.port)/?t=\(self.accessToken)"))
                case .failed(let error):
                    created.stateUpdateHandler = nil
                    created.cancel()
                    self.listener = nil
                    if preferredPort != 0, self.port == 0 {
                        self.listen(preferredPort: 0, session: session, onReady: onReady)
                    } else if self.port == 0 {
                        onReady(.failure(error))
                    }
                default: break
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

    func stop() { onQueue { stopOnQueue() } }

    private func stopOnQueue() {
        generation = UUID()
        uploadTail?.cancel()
        uploadTail = nil
        pendingUploadsCount = 0
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        port = 0
        for buffer in Array(connections.values) { finish(buffer.connection) }
    }

    private func finish(_ connection: NWConnection) {
        guard let buffer = connections.removeValue(forKey: ObjectIdentifier(connection)) else { return }
        buffer.timeout?.cancel()
        buffer.wallClockDeadline?.cancel()
        buffer.data.removeAll()
        buffer.closeAndCleanupTempFile()
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func resetTimeout(for buffer: RequestBuffer) {
        buffer.timeout?.cancel()
        let connection = buffer.connection
        let timeout = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.finish(connection)
        }
        buffer.timeout = timeout
        queue.asyncAfter(deadline: .now() + connectionTimeout, execute: timeout)
    }

    private func handleConnection(_ connection: NWConnection) {
        guard connections.count < maxConcurrentConnections else { connection.cancel(); return }
        let buffer = RequestBuffer(connection)
        connections[ObjectIdentifier(connection)] = buffer
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.finish(connection)
            default: break
            }
        }
        resetTimeout(for: buffer)
        let deadline = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.finish(connection)
        }
        buffer.wallClockDeadline = deadline
        queue.asyncAfter(deadline: .now() + maxConnectionLifetime, execute: deadline)
        connection.start(queue: queue)
        receiveNext(buffer)
    }

    private func receiveNext(_ buffer: RequestBuffer) {
        let connection = buffer.connection
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] chunk, _, complete, error in
            guard let self, self.connections[ObjectIdentifier(connection)] === buffer, !buffer.handled else { return }
            if chunk != nil { self.resetTimeout(for: buffer) }

            if buffer.header == nil {
                if let chunk { buffer.data.append(chunk) }
                if let separator = buffer.data.range(of: Data("\r\n\r\n".utf8)) {
                    guard separator.upperBound <= self.maxHeaderBytes else {
                        self.reject(buffer, status: "431 Request Header Fields Too Large"); return
                    }
                    guard let text = String(data: buffer.data[..<separator.lowerBound], encoding: .utf8),
                          let header = Self.parseHTTPHeader(text) else {
                        self.reject(buffer, status: "400 Bad Request"); return
                    }
                    guard Self.hasValidToken(in: header.target, token: self.accessToken) else {
                        self.reject(buffer, status: "401 Unauthorized"); return
                    }
                    guard self.validRequestAuthority(header) else {
                        self.reject(buffer, status: "403 Forbidden"); return
                    }
                    guard header.contentLength <= self.maxUploadBytes else {
                        self.reject(buffer, status: "413 Payload Too Large"); return
                    }
                    guard header.method != "POST" || header.contentLength > 0 else {
                        self.reject(buffer, status: "400 Bad Request"); return
                    }
                    buffer.header = header
                    let initialBody = Data(buffer.data[separator.upperBound...])
                    buffer.data.removeAll()

                    let route = URLComponents(string: header.target)?.path
                    if header.method == "POST", route == "/upload" {
                        guard self.pendingUploadsCount < self.maxPendingUploads else {
                            self.reject(buffer, status: "503 Service Unavailable"); return
                        }
                        guard let rawName = Self.extractFilenameQueryParam(from: header.target) else {
                            self.reject(buffer, status: "400 Bad Request"); return
                        }
                        let safeName = URL(fileURLWithPath: rawName).lastPathComponent
                        guard !safeName.isEmpty, safeName != ".", safeName != "..", !safeName.contains("\0") else {
                            self.reject(buffer, status: "400 Bad Request"); return
                        }
                        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("wifi_\(UUID().uuidString)", isDirectory: true)
                        let tempURL = tempDir.appendingPathComponent(safeName)
                        do {
                            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                            guard FileManager.default.createFile(atPath: tempURL.path, contents: nil) else {
                                throw CocoaError(.fileWriteUnknown)
                            }
                            let handle = try FileHandle(forWritingTo: tempURL)
                            buffer.tempDir = tempDir
                            buffer.tempURL = tempURL
                            buffer.safeFileName = safeName
                            buffer.fileHandle = handle
                            if !initialBody.isEmpty {
                                guard initialBody.count <= header.contentLength else {
                                    self.reject(buffer, status: "400 Bad Request"); return
                                }
                                try handle.write(contentsOf: initialBody)
                                buffer.bodyBytesReceived = initialBody.count
                            }
                        } catch {
                            buffer.closeAndCleanupTempFile()
                            self.reject(buffer, status: "500 Internal Server Error"); return
                        }
                    } else if !initialBody.isEmpty {
                        guard initialBody.count <= header.contentLength else {
                            self.reject(buffer, status: "400 Bad Request"); return
                        }
                        buffer.bodyBytesReceived = initialBody.count
                    }
                } else if buffer.data.count >= self.maxHeaderBytes {
                    self.reject(buffer, status: "431 Request Header Fields Too Large"); return
                }
            } else if let chunk, !chunk.isEmpty, let header = buffer.header {
                guard buffer.bodyBytesReceived + chunk.count <= header.contentLength else {
                    self.reject(buffer, status: "400 Bad Request"); return
                }
                if let handle = buffer.fileHandle {
                    do {
                        try handle.write(contentsOf: chunk)
                    } catch {
                        self.reject(buffer, status: "500 Internal Server Error"); return
                    }
                }
                buffer.bodyBytesReceived += chunk.count
            }

            if let header = buffer.header, buffer.bodyBytesReceived == header.contentLength {
                buffer.handled = true
                buffer.timeout?.cancel()
                try? buffer.fileHandle?.close()
                buffer.fileHandle = nil
                let tempDir = buffer.tempDir
                let tempURL = buffer.tempURL
                let safeName = buffer.safeFileName
                let byteCount = buffer.bodyBytesReceived
                buffer.tempDir = nil
                buffer.tempURL = nil
                self.dispatchHTTPRequest(
                    method: header.method,
                    path: header.target,
                    streamedFile: (tempDir != nil && tempURL != nil && safeName != nil) ? (tempDir!, tempURL!, safeName!, byteCount) : nil,
                    connection: connection
                )
                return
            }
            if complete || error != nil {
                self.reject(buffer, status: "400 Bad Request")
            } else {
                self.receiveNext(buffer)
            }
        }
    }

    private func reject(_ buffer: RequestBuffer, status: String) {
        buffer.handled = true
        buffer.timeout?.cancel()
        buffer.data.removeAll()
        buffer.closeAndCleanupTempFile()
        sendJSON(connection: buffer.connection, status: status, ok: false, message: "请求无效，请使用 App 显示的完整地址并重新上传")
    }

    private func dispatchHTTPRequest(
        method: String,
        path: String,
        streamedFile: (tempDir: URL, tempURL: URL, fileName: String, byteCount: Int)?,
        connection: NWConnection
    ) {
        let route = URLComponents(string: path)?.path
        if method == "GET", route == "/" {
            let html = Self.uploadPageHTML.replacingOccurrences(of: "__WIFI_TOKEN__", with: accessToken)
            sendResponse(connection: connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
            return
        }
        if method == "POST", route == "/upload" {
            guard let file = streamedFile else {
                sendJSON(connection: connection, status: "400 Bad Request", ok: false, message: "缺少文件名或上传体"); return
            }
            guard pendingUploadsCount < maxPendingUploads else {
                try? FileManager.default.removeItem(at: file.tempDir)
                sendJSON(connection: connection, status: "503 Service Unavailable", ok: false, message: "导入队列繁忙，请稍后重试")
                return
            }
            pendingUploadsCount += 1
            let uploaded = WiFiUploadedFile(fileName: file.fileName, tempFileURL: file.tempURL, byteCount: file.byteCount)
            let session = generation
            // 上传处理串行执行：并发拖入多个文件时，前一个请求仍在 await 中也不会让后一个请求读到陈旧的书籍状态。
            let previous = uploadTail
            uploadTail = Task { [weak self] in
                defer {
                    try? FileManager.default.removeItem(at: file.tempDir)
                    self?.queue.async { [weak self] in
                        guard let self, self.generation == session else { return }
                        self.pendingUploadsCount = max(0, self.pendingUploadsCount - 1)
                    }
                }
                _ = await previous?.value
                guard let self, !Task.isCancelled, self.isCurrentSession(session) else { return }
                let outcome = await self.uploadHandler(uploaded)
                guard !Task.isCancelled, self.isCurrentSession(session) else { return }
                switch outcome {
                case .success(let message):
                    self.sendJSON(connection: connection, status: "200 OK", ok: true, message: message)
                case .failure(let error):
                    self.sendJSON(connection: connection, status: "422 Unprocessable Entity", ok: false, message: error.localizedDescription)
                }
            }
            return
        }
        if let file = streamedFile {
            try? FileManager.default.removeItem(at: file.tempDir)
        }
        sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))
    }

    private func isCurrentSession(_ session: UUID) -> Bool {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return generation == session
        }
        return queue.sync { generation == session }
    }

    private func sendJSON(connection: NWConnection, status: String, ok: Bool, message: String) {
        let payload: [String: Any] = ["ok": ok, "message": message]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        sendResponse(connection: connection, status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    private func sendResponse(connection: NWConnection, status: String, contentType: String, body: Data) {
        queue.async { [weak self] in
            guard let self, self.connections[ObjectIdentifier(connection)] != nil else { return }
            let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n\r\n"
            var full = Data(header.utf8)
            full.append(body)
            connection.send(content: full, completion: .contentProcessed { [weak self] _ in
                self?.finish(connection)
            })
        }
    }

    private static func hasValidToken(in path: String, token: String) -> Bool {
        guard let items = URLComponents(string: path)?.queryItems?.filter({ $0.name == "t" }),
              items.count == 1,
              let candidate = items[0].value else { return false }
        return ThemeLiveBridgeServer.constantTimeEquals(candidate, token)
    }

    /// Intentionally supports Content-Length framing only (no chunked requests or pipelining).
    static func parseHTTPHeader(_ text: String, allowedMethods: Set<String> = ["GET", "POST"]) -> Header? {
        let lines = text.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, allowedMethods.contains(String(first[0])), first[1].hasPrefix("/"),
              !first[1].hasPrefix("//"), first[2] == "HTTP/1.1" else { return nil }
        var fields: [String: String] = [:]
        let tokenCharacters = CharacterSet(charactersIn: "!#$%&'*+-.^_\u{0060}|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<colon])
            guard !name.isEmpty, name.unicodeScalars.allSatisfy({ tokenCharacters.contains($0) }) else { return nil }
            let key = name.lowercased()
            guard fields[key] == nil else { return nil }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.contains("\r"), !value.contains("\n") else { return nil }
            fields[key] = value
        }
        guard fields["transfer-encoding"] == nil else { return nil }
        var length = 0
        if let raw = fields["content-length"] {
            guard !raw.isEmpty, raw.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let parsed = Int(raw) else { return nil }
            length = parsed
        }
        return Header(method: String(first[0]), target: String(first[1]), fields: fields, contentLength: length)
    }

    private func validRequestAuthority(_ header: Header) -> Bool {
        guard let host = header.fields["host"]?.lowercased(),
              ["\(advertisedHost):\(port)", "127.0.0.1:\(port)"].contains(host) else { return false }
        if let origin = header.fields["origin"] {
            guard origin.lowercased() == "http://" + host else { return false }
        }
        return true
    }

    private static func extractFilenameQueryParam(from path: String) -> String? {
        URLComponents(string: path)?.queryItems?.first(where: { $0.name == "filename" })?.value
    }

    /// Reads the device's active Wi-Fi IPv4 address (`en0`).
    static func localWiFiIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            guard let addr = interface.ifa_addr else { continue }
            let addrFamily = addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    let ip = String(decoding: hostname.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
                    if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                        address = ip
                        if name == "en0" { break }
                    }
                }
            }
        }
        return address
    }

    // MARK: - Embedded Tactile Bookcraft Drag-and-Drop Web UI

    private static let uploadPageHTML = """
    <!DOCTYPE html>
    <html lang="zh-Hans">
    <head>
      <meta charset="UTF-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <title>观页 · Wi-Fi 传书</title>
      <style>
        body { margin:0; font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif; background:#f6f1e6; color:#2b2118; display:flex; justify-content:center; padding:40px 20px; }
        .card { width:100%; max-width:520px; background:#fffdf8; border:1px solid rgba(120,96,68,0.18); border-radius:24px; padding:28px; box-shadow:0 14px 32px rgba(72,54,32,0.10); }
        h1 { margin:0 0 6px; font-family:"Songti SC",Georgia,serif; font-size:28px; }
        p.sub { margin:0 0 22px; color:#7a6855; font-size:14px; }
        .drop { border:2px dashed rgba(182,59,43,0.45); border-radius:18px; padding:38px 20px; text-align:center; background:#faf5eb; cursor:pointer; transition:all 0.2s; }
        .drop.over { background:#f3e5d5; border-color:#b63b2b; }
        .btn { display:inline-block; margin-top:14px; background:#3b2d20; color:#faf5ec; border:none; border-radius:999px; padding:10px 22px; font-size:14px; font-weight:600; cursor:pointer; }
        ul { list-style:none; padding:0; margin:20px 0 0; }
        li { padding:10px 12px; border-radius:12px; background:#f7f2e8; margin-bottom:8px; font-size:13px; display:flex; justify-content:space-between; gap:10px; }
        .ok { color:#246b45; font-weight:600; }
        .err { color:#b63b2b; font-weight:600; }
      </style>
    </head>
    <body>
      <div class="card">
        <h1>观页 · Wi-Fi 传书</h1>
        <p class="sub">拖拽或选择本地 <b>.txt/.epub/.pdf/.cbz</b> 书籍、<b>.mp3/.m4a/.m4b</b> 有声书（多选自动合并分集）、<b>.json</b> 书源/净化规则、<b>.ttf/.otf</b> 字体、<b>.qtheme</b> 主题包，以及 <b>.guanyesplash/.guanyeloader/.guanyewidget</b> 动效与组件直接传进手机。</p>
        <div id="drop" class="drop">
          <div>将文件拖到此处，或点击下方按钮选择</div>
          <button class="btn" type="button" onclick="document.getElementById('picker').click()">选择文件上传</button>
          <input id="picker" type="file" multiple accept=".txt,.epub,.pdf,.cbz,.mp3,.m4a,.m4b,.aac,.wav,.flac,.json,.ttf,.otf,.ttc,.qtheme,.guanyesplash,.guanyeloader,.guanyewidget,.zip" style="display:none" />
        </div>
        <ul id="list"></ul>
      </div>
      <script>
        const drop = document.getElementById('drop');
        const picker = document.getElementById('picker');
        const list = document.getElementById('list');
        async function uploadFiles(files) {
          const ordered = Array.from(files).sort((a, b) => a.name.localeCompare(b.name, 'zh', { numeric: true }));
          for (const f of ordered) {
            const li = document.createElement('li');
            const nameSpan = document.createElement('span');
            nameSpan.textContent = f.name;
            const statusSpan = document.createElement('span');
            statusSpan.textContent = '上传中...';
            li.append(nameSpan, statusSpan);
            list.prepend(li);
            try {
              const res = await fetch('/upload?t=__WIFI_TOKEN__&filename=' + encodeURIComponent(f.name), { method: 'POST', body: f });
              const data = await res.json();
              li.lastElementChild.className = data.ok ? 'ok' : 'err';
              li.lastElementChild.textContent = data.message || (data.ok ? '完成' : '失败');
            } catch (e) {
              li.lastElementChild.className = 'err';
              li.lastElementChild.textContent = '网络中断';
            }
          }
        }
        picker.addEventListener('change', e => uploadFiles(e.target.files));
        drop.addEventListener('dragover', e => { e.preventDefault(); drop.classList.add('over'); });
        drop.addEventListener('dragleave', () => drop.classList.remove('over'));
        drop.addEventListener('drop', e => { e.preventDefault(); drop.classList.remove('over'); uploadFiles(e.dataTransfer.files); });
      </script>
    </body>
    </html>
    """
}
