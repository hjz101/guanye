import Foundation
import XCTest
@testable import NovelReader

final class EdgeTTSTransportTests: XCTestCase {
    func testCancellationClosesStalledSendWithoutRetry() async throws {
        let socket = StubEdgeSocket(stallSend: true)
        try await assertCancellation(socket)
    }

    func testCancellationClosesStalledReceiveWithoutRetry() async throws {
        try await assertCancellation(StubEdgeSocket(events: [.stall]))
    }

    func testCancellationAfterPartialAudioCannotReturnSuccess() async throws {
        let header = Data("Path:audio\r\n".utf8)
        var frame = Data([UInt8(header.count >> 8), UInt8(header.count & 255)])
        frame.append(header)
        frame.append(Data([1, 2, 3]))
        try await assertCancellation(StubEdgeSocket(events: [.message(.data(frame)), .stall]))
    }

    func testNativeCancellationTimeoutAndNetworkErrorsAreNotRetried() async {
        for code in [URLError.cancelled, .timedOut, .networkConnectionLost] {
            let factory = StubEdgeSocketFactory([StubEdgeSocket(events: [.failure(URLError(code))])])
            do {
                _ = try await synthesize(factory)
                XCTFail("Transport failure returned success")
            } catch {
                if code == .cancelled {
                    XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled)
                } else {
                    XCTAssertEqual((error as? URLError)?.code, code)
                }
            }
            XCTAssertEqual(factory.count, 1)
        }
    }

    func testEmptyAudioIsNotRetried() async {
        let factory = StubEdgeSocketFactory([StubEdgeSocket(events: [.message(.string("Path:turn.end"))])])
        do { _ = try await synthesize(factory); XCTFail("Empty audio returned success") } catch { }
        XCTAssertEqual(factory.count, 1)
    }

    func testMissingInvalidAndUnchangedClockDatesDoNotRetry403() async {
        for date in [nil, "invalid", httpDate(.now)] {
            _ = EdgeTTSDRM.adjustClockSkew(fromServerDateHeader: httpDate(.now))
            let factory = StubEdgeSocketFactory([StubEdgeSocket(
                status: 403, date: date, events: [.failure(URLError(.badServerResponse))])])
            do { _ = try await synthesize(factory); XCTFail("403 returned success") } catch { }
            XCTAssertEqual(factory.count, 1)
        }
    }

    func testOnlyConfirmed403ClockCorrectionRetriesAndOnlyOnce() async {
        defer { _ = EdgeTTSDRM.adjustClockSkew(fromServerDateHeader: httpDate(.now)) }
        let date = httpDate(Date().addingTimeInterval(3600))
        let factory = StubEdgeSocketFactory([
            StubEdgeSocket(status: 403, date: date, events: [.failure(URLError(.badServerResponse))]),
            StubEdgeSocket(status: 403, date: date, events: [.failure(URLError(.badServerResponse))])
        ])
        do { _ = try await synthesize(factory); XCTFail("403 returned success") } catch { }
        XCTAssertEqual(factory.count, 2)
    }

    func testOrdinaryFailureWithServerDateDoesNotTriggerClockRetry() async {
        let factory = StubEdgeSocketFactory([StubEdgeSocket(status: 500, date: httpDate(Date().addingTimeInterval(3600)),
            events: [.failure(URLError(.badServerResponse))])])
        do { _ = try await synthesize(factory); XCTFail("500 returned success") } catch { }
        XCTAssertEqual(factory.count, 1)
    }

    private func assertCancellation(_ socket: StubEdgeSocket) async throws {
        let factory = StubEdgeSocketFactory([socket])
        let task = Task {
            try await TTSRemoteSynthesizer.synthesizeEdgeTTS(text: "测试", voice: "zh-CN-XiaoxiaoNeural",
                rateMultiplier: 1, makeSocket: { factory.make($0) })
        }
        await fulfillment(of: [socket.waiting], timeout: 1)
        task.cancel()
        // A cancellation-ignoring receive would otherwise leave this test suspended forever.
        let finished = expectation(description: "cancelled exchange finished")
        Task {
            do { _ = try await task.value; XCTFail("Cancelled exchange returned partial audio") }
            catch { XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled) }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 1)
        socket.close()
        XCTAssertEqual(factory.count, 1)
        XCTAssertTrue(socket.wasClosed)
    }

    private func synthesize(_ factory: StubEdgeSocketFactory) async throws -> Data {
        try await TTSRemoteSynthesizer.synthesizeEdgeTTS(text: "测试", voice: "zh-CN-XiaoxiaoNeural",
            rateMultiplier: 1, makeSocket: { factory.make($0) })
    }

    private func httpDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.string(from: date)
    }
}

private final class StubEdgeSocketFactory: @unchecked Sendable {
    private let lock = NSLock()
    private let sockets: [StubEdgeSocket]
    private var requests = 0
    init(_ sockets: [StubEdgeSocket]) { self.sockets = sockets }
    var count: Int { lock.withLock { requests } }
    func make(_ request: URLRequest) -> any EdgeTTSSocket {
        lock.withLock {
            let index = requests
            requests += 1
            return sockets[min(index, sockets.count - 1)]
        }
    }
}

private final class StubEdgeSocket: EdgeTTSSocket, @unchecked Sendable {
    enum Event { case message(URLSessionWebSocketTask.Message), failure(any Error), stall }
    let waiting = XCTestExpectation(description: "socket is stalled")
    let handshakeResponse: HTTPURLResponse?
    private let lock = NSLock()
    private let stallSend: Bool
    private var events: [Event]
    private var sendContinuation: CheckedContinuation<Void, any Error>?
    private var receiveContinuation: CheckedContinuation<URLSessionWebSocketTask.Message, any Error>?
    private var closed = false
    var wasClosed: Bool { lock.withLock { closed } }
    init(stallSend: Bool = false, status: Int = 101, date: String? = nil, events: [Event] = []) {
        self.stallSend = stallSend
        self.events = events
        self.handshakeResponse = HTTPURLResponse(url: URL(string: "https://edge.test")!, statusCode: status,
            httpVersion: nil, headerFields: date.map { ["Date": $0] })
    }
    func resume() {}
    func close() {
        let continuations = lock.withLock {
            closed = true
            let values = (sendContinuation, receiveContinuation)
            sendContinuation = nil
            receiveContinuation = nil
            return values
        }
        continuations.0?.resume(throwing: URLError(.cancelled))
        continuations.1?.resume(throwing: URLError(.cancelled))
    }
    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        guard stallSend else { return }
        try await withCheckedThrowingContinuation { continuation in
            let cancelled = lock.withLock {
                if closed { return true }
                sendContinuation = continuation
                return false
            }
            if cancelled { continuation.resume(throwing: URLError(.cancelled)) }
            else { waiting.fulfill() }
        }
    }
    func receive() async throws -> URLSessionWebSocketTask.Message {
        let event = lock.withLock { events.isEmpty ? .failure(URLError(.networkConnectionLost)) : events.removeFirst() }
        switch event {
        case .message(let message): return message
        case .failure(let error): throw error
        case .stall:
            return try await withCheckedThrowingContinuation { continuation in
                let cancelled = lock.withLock {
                    if closed { return true }
                    receiveContinuation = continuation
                    return false
                }
                if cancelled { continuation.resume(throwing: URLError(.cancelled)) }
                else { waiting.fulfill() }
            }
        }
    }
}
