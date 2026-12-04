import Darwin
import Foundation
import Network

struct WiFiUploadedFile: Sendable {
    let fileName: String
    let tempFileURL: URL
    let byteCount: Int
}

/// Lightweight local HTTP server built purely on Apple's Network.framework (`NWListener`).
/// Serves a drag-and-drop upload page at `GET /` and accepts raw binary uploads at `POST /upload?filename=...`.
final class WiFiTransferServer: @unchecked Sendable {
    typealias UploadHandler = @Sendable (WiFiUploadedFile) async -> Result<String, Error>

    private let queue = DispatchQueue(label: "com.novelreader.wifi.server", qos: .userInitiated)
    private var listener: NWListener?
    private let uploadHandler: UploadHandler
    private let maxUploadBytes = 80 * 1024 * 1024 // 80 MB guard

    private(set) var boundPort: UInt16 = 0

    init(uploadHandler: @escaping UploadHandler) {
        self.uploadHandler = uploadHandler
    }

    func start(preferredPort: UInt16 = 8080, onReady: @escaping @Sendable (Result<String, Error>) -> Void) {
        stop()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        let createdListener: NWListener
        if preferredPort > 0, let port = NWEndpoint.Port(rawValue: preferredPort),
           let l = try? NWListener(using: params, on: port) {
            createdListener = l
        } else if let fallback = try? NWListener(using: params) {
            createdListener = fallback
        } else {
            onReady(.failure(BookProviderError.networkError("无法初始化本地监听端口")))
            return
        }

        listener = createdListener
        final class ReadyOnceBox: @unchecked Sendable {
            var fired = false
        }
        let readyBox = ReadyOnceBox()

        createdListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !readyBox.fired else { return }
                readyBox.fired = true
                let actualPort = createdListener.port?.rawValue ?? preferredPort
                self.boundPort = actualPort
                let hostIP = Self.localWiFiIPv4Address() ?? "127.0.0.1"
                onReady(.success("http://\(hostIP):\(actualPort)"))
            case .failed(let err):
                guard !readyBox.fired else { return }
                readyBox.fired = true
                onReady(.failure(err))
            default:
                break
            }
        }

        createdListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        createdListener.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        boundPort = 0
    }

    // MARK: - Connection & HTTP Parsing

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)

        final class RequestBuffer: @unchecked Sendable {
            var data = Data()
            var headerEndIndex: Int?
            var expectedBodyLength: Int = 0
            var method: String = ""
            var path: String = ""
            var handled = false
        }

        let buf = RequestBuffer()

        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] chunk, _, isComplete, error in
                guard let self else {
                    connection.cancel()
                    return
                }
                if let chunk, !chunk.isEmpty {
                    buf.data.append(chunk)
                }

                if buf.headerEndIndex == nil,
                   let sepRange = buf.data.range(of: Data("\r\n\r\n".utf8)) {
                    let headerData = buf.data[..<sepRange.lowerBound]
                    let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                    let parsed = Self.parseHTTPHeader(headerStr)
                    buf.method = parsed.method
                    buf.path = parsed.path
                    buf.expectedBodyLength = parsed.contentLength
                    buf.headerEndIndex = sepRange.upperBound

                    if buf.expectedBodyLength > self.maxUploadBytes {
                        self.sendResponse(connection: connection, status: "413 Payload Too Large", contentType: "application/json", body: Data(#"{"ok":false,"message":"文件超过 80MB 限制"}"#.utf8))
                        return
                    }
                }

                if let headerEnd = buf.headerEndIndex {
                    let receivedBodyBytes = buf.data.count - headerEnd
                    if receivedBodyBytes >= buf.expectedBodyLength || isComplete {
                        guard !buf.handled else { return }
                        buf.handled = true
                        let bodyEnd = min(buf.data.count, headerEnd + buf.expectedBodyLength)
                        let bodyData = buf.expectedBodyLength > 0 ? Data(buf.data[headerEnd..<bodyEnd]) : Data()
                        self.dispatchHTTPRequest(method: buf.method, path: buf.path, body: bodyData, connection: connection)
                        return
                    }
                }

                if error != nil || isComplete {
                    connection.cancel()
                } else {
                    receiveNext()
                }
            }
        }

        receiveNext()
    }

    private func dispatchHTTPRequest(method: String, path: String, body: Data, connection: NWConnection) {
        if method == "GET" && (path == "/" || path.hasPrefix("/?")) {
            sendResponse(
                connection: connection,
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: Data(Self.uploadPageHTML.utf8)
            )
            return
        }

        if method == "POST" && path.hasPrefix("/upload") {
            let rawName = Self.extractFilenameQueryParam(from: path) ?? "uploaded_\(Int(Date().timeIntervalSince1970)).txt"
            let safeName = URL(fileURLWithPath: rawName).lastPathComponent
            guard !safeName.isEmpty, safeName != ".", safeName != ".." else {
                sendJSON(connection: connection, status: "400 Bad Request", ok: false, message: "无效文件名")
                return
            }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("wifi_\(UUID().uuidString.prefix(8))_\(safeName)")
            do {
                try body.write(to: tempURL, options: .atomic)
            } catch {
                sendJSON(connection: connection, status: "500 Internal Server Error", ok: false, message: "写入临时文件失败")
                return
            }

            let uploaded = WiFiUploadedFile(fileName: safeName, tempFileURL: tempURL, byteCount: body.count)
            Task {
                let outcome = await self.uploadHandler(uploaded)
                try? FileManager.default.removeItem(at: tempURL)
                switch outcome {
                case .success(let msg):
                    self.sendJSON(connection: connection, status: "200 OK", ok: true, message: msg)
                case .failure(let err):
                    self.sendJSON(connection: connection, status: "422 Unprocessable Entity", ok: false, message: err.localizedDescription)
                }
            }
            return
        }

        sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))
    }

    private func sendJSON(connection: NWConnection, status: String, ok: Bool, message: String) {
        let payload: [String: Any] = ["ok": ok, "message": message]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        sendResponse(connection: connection, status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    private func sendResponse(connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var full = Data(header.utf8)
        full.append(body)
        connection.send(content: full, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Helpers

    private static func parseHTTPHeader(_ header: String) -> (method: String, path: String, contentLength: Int) {
        let lines = header.components(separatedBy: "\r\n")
        let firstParts = (lines.first ?? "").split(separator: " ")
        let method = firstParts.indices.contains(0) ? String(firstParts[0]).uppercased() : "GET"
        let path = firstParts.indices.contains(1) ? String(firstParts[1]) : "/"
        var contentLength = 0
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let raw = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                contentLength = Int(raw) ?? 0
            }
        }
        return (method, path, max(0, contentLength))
    }

    private static func extractFilenameQueryParam(from path: String) -> String? {
        guard let components = URLComponents(string: "http://localhost" + path) else { return nil }
        return components.queryItems?.first(where: { $0.name == "filename" })?.value
    }

    /// Reads the device's active Wi-Fi IPv4 address (`en0`).
    static func localWiFiIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    let ip = String(cString: hostname)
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
        <p class="sub">拖拽或选择本地 <b>.txt/.epub</b> 小说、<b>.mp3/.m4a/.m4b</b> 有声书（多选自动合并分集）、<b>.json</b> 书源/净化规则、<b>.ttf/.otf</b> 字体或 <b>.qtheme</b> 主题包直接传进手机。</p>
        <div id="drop" class="drop">
          <div>将文件拖到此处，或点击下方按钮选择</div>
          <button class="btn" type="button" onclick="document.getElementById('picker').click()">选择文件上传</button>
          <input id="picker" type="file" multiple accept=".txt,.epub,.mp3,.m4a,.m4b,.aac,.wav,.flac,.json,.ttf,.otf,.ttc,.qtheme,.zip" style="display:none" />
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
            li.innerHTML = `<span>${f.name}</span><span>上传中...</span>`;
            list.prepend(li);
            try {
              const res = await fetch('/upload?filename=' + encodeURIComponent(f.name), { method: 'POST', body: f });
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
