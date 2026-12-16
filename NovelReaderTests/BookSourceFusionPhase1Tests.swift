import Foundation
import XCTest
@testable import NovelReader

final class BookSourceFusionPhase1Tests: XCTestCase {

    func testParseURLSpecExtractsWebViewOptions() {
        let base = "/search?q={{key}}"
        let spec = base + #",{"method":"GET","webView":true,"webJs":"document.body.innerText","webViewDelayTime":600}"#
        let (url, option) = LegadoNetwork.parseURLSpec(spec)

        XCTAssertEqual(url, base)
        XCTAssertEqual(option?.method, "GET")
        XCTAssertEqual(option?.webView, true)
        XCTAssertEqual(option?.webJs, "document.body.innerText")
        XCTAssertEqual(option?.webViewDelayTime, 600)
    }

    func testParseURLSpecLenientStringWebViewFlag() {
        let spec = #"/chapter/1,{"webView":"true","webViewDelayTime":"450"}"#
        let (_, option) = LegadoNetwork.parseURLSpec(spec)

        XCTAssertEqual(option?.webView, true)
        XCTAssertEqual(option?.webViewDelayTime, 450)
    }

    func testConcurrentRateLimiterParsesIntervalAndFractionSpecs() {
        let single = LegadoConcurrentRateLimiter.parseRateSpec("1000")
        XCTAssertEqual(single, LegadoConcurrentRateLimiter.RateSpec(maxRequests: 1, windowMilliseconds: 1000))

        let fraction = LegadoConcurrentRateLimiter.parseRateSpec("3/1500")
        XCTAssertEqual(fraction, LegadoConcurrentRateLimiter.RateSpec(maxRequests: 3, windowMilliseconds: 1500))

        XCTAssertNil(LegadoConcurrentRateLimiter.parseRateSpec(""))
        XCTAssertNil(LegadoConcurrentRateLimiter.parseRateSpec("0"))
        XCTAssertNil(LegadoConcurrentRateLimiter.parseRateSpec("0/1000"))
        XCTAssertNil(LegadoConcurrentRateLimiter.parseRateSpec("abc"))
    }

    func testConcurrentRateLimiterEnforcesWindowDelay() async throws {
        let limiter = LegadoConcurrentRateLimiter()
        let key = "source-rate-test-key"

        let start = ProcessInfo.processInfo.systemUptime
        try await limiter.waitIfNeeded(sourceKey: key, concurrentRate: "1/120")
        try await limiter.waitIfNeeded(sourceKey: key, concurrentRate: "1/120")
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000.0

        XCTAssertGreaterThanOrEqual(elapsedMs, 95.0, "Second request should wait for rate window")
    }

    func testLegadoBookSourceDecodesAndEncodesConcurrentRate() throws {
        let json = """
        {
          "bookSourceUrl": "source-limit-unit-test",
          "bookSourceName": "限流测试源",
          "concurrentRate": "2/1000",
          "enabled": true
        }
        """
        let decoded = try JSONDecoder().decode(LegadoBookSource.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.concurrentRate, "2/1000")

        let roundTripped = try JSONDecoder().decode(LegadoBookSource.self, from: try JSONEncoder().encode(decoded))
        XCTAssertEqual(roundTripped.concurrentRate, "2/1000")
    }

    @MainActor
    func testVerificationWaitAndUIBridgeRoundTrip() {
        let bridge = LegadoUIBridge.shared
        let wait = LegadoVerificationWait()
        let reqID = bridge.requestVerificationCode(
            requestID: wait.requestID,
            imageURL: "data:image/png;base64,iVBORw0KGgo=",
            sourceName: "测试书源",
            sourceKey: "local-test-source",
            baseUrl: "/base",
            sourceHeaderJSON: nil,
            enabledCookieJar: true
        ) { code in
            wait.complete(code)
        }

        XCTAssertEqual(bridge.activeVerificationRequest?.id, reqID)
        bridge.finishVerification(requestID: reqID, code: "8A4K")
        XCTAssertNil(bridge.activeVerificationRequest)
        XCTAssertTrue(wait.isComplete)
        XCTAssertEqual(wait.value, "8A4K")
    }
}
