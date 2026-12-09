import Darwin
import Foundation
import XCTest
import SwiftData
@testable import NovelReader

final class WiFiTransferServerTests: XCTestCase {
    private func start(_ server: WiFiTransferServer, port: UInt16 = 0) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            server.start(preferredPort: port) { continuation.resume(with: $0) }
        }
    }

    private func connectSocket(port: UInt16) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard result == 0 else { close(fd); throw POSIXError(.ECONNREFUSED) }
        return fd
    }

    private func send(_ text: String, on fd: Int32) {
        let data = Data(text.utf8)
        data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                guard written > 0 else { return }
                offset += written
            }
        }
    }

    private func response(port: UInt16, request: String) throws -> String {
        let fd = try connectSocket(port: port)
        defer { close(fd) }
        send(request, on: fd)
        shutdown(fd, SHUT_WR)
        var output = Data()
        var bytes = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = recv(fd, &bytes, bytes.count, 0)
            if count <= 0 { break }
            output.append(contentsOf: bytes.prefix(count))
        }
        return String(decoding: output, as: UTF8.self)
    }

    func testUnauthorizedAndCrossSiteRequestsNeverImport() async throws {
        let server = WiFiTransferServer { _ in XCTFail("Unauthorized upload imported"); return .success("bad") }
        _ = try await start(server)
        defer { server.stop() }
        let port = server.boundPort
        for method in ["GET", "POST"] {
            for token in ["", "wrong"] {
                let result = try response(port: port, request: "\(method) /?t=\(token) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Length: 1\r\n\r\nx")
                XCTAssertTrue(result.hasPrefix("HTTP/1.1 401"), result)
            }
        }
        for extra in ["Host: attacker.example:\(port)", "Host: 127.0.0.1:\(port)\r\nOrigin: https://attacker.example", "Host: 127.0.0.1:\(port)\r\nOrigin: null"] {
            let result = try response(port: port, request: "POST /upload?t=\(server.token)&filename=bad.txt HTTP/1.1\r\n\(extra)\r\nContent-Length: 1\r\n\r\nx")
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 403"), result)
        }
    }

    func testInvalidFramingAndTruncatedBodiesNeverImport() async throws {
        let server = WiFiTransferServer { _ in XCTFail("Malformed upload imported"); return .success("bad") }
        _ = try await start(server)
        defer { server.stop() }
        for framing in ["Content-Length: nope", "Content-Length: -1", "Content-Length: 1\r\nContent-Length: 1", "Content-Length: 1\r\nTransfer-Encoding: chunked", "Content-Length: 10", "Content-Length: 0", ""] {
            let result = try response(port: server.boundPort, request: "POST /upload?t=\(server.token)&filename=bad.txt HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\n\(framing)\r\n\r\nx")
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 400"), "\(framing): \(result)")
        }
        let oversized = try response(port: server.boundPort, request: "POST /upload?t=\(server.token) HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\nContent-Length: 536870913\r\n\r\n")
        XCTAssertTrue(oversized.hasPrefix("HTTP/1.1 413"))
        let headers = try response(port: server.boundPort, request: "GET /?t=\(server.token) HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\nX-Large: " + String(repeating: "a", count: 17_000) + "\r\n\r\n")
        XCTAssertTrue(headers.hasPrefix("HTTP/1.1 431"))
    }

    func testEightConnectionsRemainCountedUntilClosedAndStopCancelsThem() async throws {
        let server = WiFiTransferServer { _ in .success("ok") }
        _ = try await start(server)
        var sockets: [Int32] = []
        defer { sockets.forEach { close($0) }; server.stop() }
        for _ in 0..<8 {
            let fd = try connectSocket(port: server.boundPort)
            sockets.append(fd)
            send("GET / HTTP/1.1\r\n", on: fd)
        }
        // A subsequent complete request is ordered after all accepted connections on the server queue.
        let rejected = try response(port: server.boundPort, request: "GET /?t=\(server.token) HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\n\r\n")
        XCTAssertTrue(rejected.isEmpty, "Ninth connection was accepted")
        server.stop()
        for fd in sockets {
            var byte: UInt8 = 0
            XCTAssertEqual(recv(fd, &byte, 1, 0), 0, "stop left a connection alive")
        }
    }

    func testRestartRotatesTokenAndOccupiedPortFallsBack() async throws {
        let server = WiFiTransferServer { _ in .success("ok") }
        _ = try await start(server)
        let oldToken = server.token
        let occupiedPort = server.boundPort
        let second = WiFiTransferServer { _ in .success("ok") }
        _ = try await start(second, port: occupiedPort)
        defer { server.stop(); second.stop() }
        XCTAssertNotEqual(second.boundPort, occupiedPort)
        _ = try await start(server)
        XCTAssertNotEqual(server.token, oldToken)
        let result = try response(port: server.boundPort, request: "GET /?t=\(oldToken) HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\n\r\n")
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 401"))
    }

    func testUploadKeepsBasenameAndCleansTemporaryDirectoryAfterHandlerFailure() async throws {
        final class Capture: @unchecked Sendable { var url: URL? }
        let capture = Capture()
        let server = WiFiTransferServer { uploaded in
            capture.url = uploaded.tempFileURL
            XCTAssertEqual(uploaded.fileName, "原书名.txt")
            XCTAssertEqual(try? String(contentsOf: uploaded.tempFileURL, encoding: .utf8), "x")
            return .failure(BookProviderError.unsupportedEncoding)
        }
        _ = try await start(server)
        defer { server.stop() }
        let name = "../原书名.txt".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let result = try response(port: server.boundPort, request: "POST /upload?t=\(server.token)&filename=\(name) HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\nContent-Length: 1\r\n\r\nx")
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 422"))
        let url = try XCTUnwrap(capture.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    func testIncompleteConnectionExpiresAndFreesSlotAfterThirtySeconds() async throws {
        let server = WiFiTransferServer { _ in XCTFail("Incomplete upload imported"); return .success("bad") }
        _ = try await start(server)
        defer { server.stop() }
        let fd = try connectSocket(port: server.boundPort)
        defer { close(fd) }
        send("POST /upload?t=\(server.token)&filename=incomplete.txt HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\nContent-Length: 4\r\n\r\nx", on: fd)
        var timeout = timeval(tv_sec: 35, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let began = Date()
        var byte: UInt8 = 0
        XCTAssertEqual(recv(fd, &byte, 1, 0), 0)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(began), 28)
        XCTAssertLessThan(Date().timeIntervalSince(began), 34)
        let page = try response(port: server.boundPort, request: "GET /?t=\(server.token) HTTP/1.1\r\nHost: 127.0.0.1:\(server.boundPort)\r\n\r\n")
        XCTAssertTrue(page.hasPrefix("HTTP/1.1 200"))
    }

    @MainActor
    func testWiFiBookSourcesAreDisabledForNewAndExistingRecords() throws {
        let schema = Schema([BookSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        context.insert(BookSourceRecord(sourceURL: "https://existing.example", name: "old", enabled: true, rawJSON: "{}"))
        let json = Data("""
        [{"bookSourceUrl":"https://existing.example","bookSourceName":"existing","enabled":true},
         {"bookSourceUrl":"https://new.example","bookSourceName":"new","enabled":true}]
        """.utf8)
        let message = try WiFiTransferView.importBookSources(LegadoBookSource.decodeSources(from: json), into: context)
        let records = try context.fetch(FetchDescriptor<BookSourceRecord>())
        XCTAssertEqual(records.count, 2)
        XCTAssertTrue(records.allSatisfy { !$0.enabled })
        XCTAssertTrue(records.allSatisfy { $0.parsedSource?.enabled == false })
        XCTAssertTrue(message.contains("禁用"))
    }

    func testHTTPGetPageAndRawBinaryUpload() async throws {
        final class UploadCapture: @unchecked Sendable {
            var fileName: String = ""
            var content: String = ""
            var tempURL: URL?
        }
        let capture = UploadCapture()

        let server = WiFiTransferServer { uploaded in
            capture.fileName = uploaded.fileName
            capture.tempURL = uploaded.tempFileURL
            capture.content = (try? String(contentsOf: uploaded.tempFileURL, encoding: .utf8)) ?? ""
            return .success("已接收 \(uploaded.fileName)")
        }

        let baseURLString: String = try await withCheckedThrowingContinuation { cont in
            server.start(preferredPort: 0) { res in
                cont.resume(with: res)
            }
        }
        defer { server.stop() }

        let port = server.boundPort
        XCTAssertGreaterThan(port, 0)
        XCTAssertTrue(baseURLString.contains(":\(port)"))

        // Use loopback directly for deterministic CI/Simulator HTTP testing
        let pageURL = URL(string: "http://127.0.0.1:\(port)/?t=\(server.token)")!
        let (pageData, pageResp) = try await URLSession.shared.data(from: pageURL)
        XCTAssertEqual((pageResp as? HTTPURLResponse)?.statusCode, 200)
        let html = String(data: pageData, encoding: .utf8) ?? ""
        XCTAssertTrue(html.contains("Wi-Fi 传书"))
        XCTAssertTrue(html.contains("/upload?t=\(server.token)&filename="))
        XCTAssertFalse(html.contains("__WIFI_TOKEN__"))

        let encodedName = "测试小说.txt".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let uploadURL = URL(string: "http://127.0.0.1:\(port)/upload?t=\(server.token)&filename=\(encodedName)")!
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        let sampleNovel = "第一章 启程\n这是通过局域网 Wi-Fi 上传的测试正文。"
        req.httpBody = Data(sampleNovel.utf8)

        let (respData, uploadResp) = try await URLSession.shared.data(for: req)
        XCTAssertEqual((uploadResp as? HTTPURLResponse)?.statusCode, 200)
        let respJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: respData) as? [String: Any])
        XCTAssertEqual(respJSON["ok"] as? Bool, true)
        XCTAssertEqual(capture.fileName, "测试小说.txt")
        XCTAssertEqual(capture.content, sampleNovel)
        let tempURL = try XCTUnwrap(capture.tempURL)
        XCTAssertEqual(tempURL.lastPathComponent, "测试小说.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempURL.deletingLastPathComponent().path))
    }
}
