import Foundation
import XCTest
@testable import NovelReader

final class WiFiTransferServerTests: XCTestCase {
    func testHTTPGetPageAndRawBinaryUpload() async throws {
        final class UploadCapture: @unchecked Sendable {
            var fileName: String = ""
            var content: String = ""
        }
        let capture = UploadCapture()

        let server = WiFiTransferServer { uploaded in
            capture.fileName = uploaded.fileName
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
        let pageURL = URL(string: "http://127.0.0.1:\(port)/")!
        let (pageData, pageResp) = try await URLSession.shared.data(from: pageURL)
        XCTAssertEqual((pageResp as? HTTPURLResponse)?.statusCode, 200)
        let html = String(data: pageData, encoding: .utf8) ?? ""
        XCTAssertTrue(html.contains("Wi-Fi 传书"))

        let encodedName = "测试小说.txt".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let uploadURL = URL(string: "http://127.0.0.1:\(port)/upload?filename=\(encodedName)")!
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
    }
}
