import Foundation
import XCTest
@testable import NovelReader

final class DiagnosticLogTests: XCTestCase {
    func testDetailedTogglePersistsAcrossInstancesAndGatesDebugLogs() throws {
        let suite = "DiagnosticToggle.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DiagLogs-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }

        let log1 = AppDiagnosticLog(directory: dir, defaults: defaults)
        XCTAssertFalse(log1.isDetailedLoggingEnabled)

        log1.debug(.legado, "detailed-hidden-when-off")
        log1.info(.app, "standard-info-kept")
        log1.error(.audio, "standard-error-kept")

        let beforeToggle = log1.readStoredLines()
        XCTAssertFalse(beforeToggle.contains { $0.contains("detailed-hidden-when-off") })
        XCTAssertTrue(beforeToggle.contains { $0.contains("standard-info-kept") })
        XCTAssertTrue(beforeToggle.contains { $0.contains("standard-error-kept") })

        log1.isDetailedLoggingEnabled = true
        log1.debug(.legado, "detailed-persisted-when-on")
        log1.flush()

        // New instance simulates app relaunch reading persisted UserDefaults & disk file.
        let log2 = AppDiagnosticLog(directory: dir, defaults: defaults)
        XCTAssertTrue(log2.isDetailedLoggingEnabled)
        let afterRelaunch = log2.readStoredLines()
        XCTAssertTrue(afterRelaunch.contains { $0.contains("detailed-persisted-when-on") })
    }

    func testSanitizerStripsCredentialsAndURLQueriesAndRespectsPrivacyLock() throws {
        let suite = "DiagnosticSanitize.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DiagSanitize-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = AppDiagnosticLog(directory: dir, defaults: defaults)
        log.isDetailedLoggingEnabled = true

        log.debug(.legado, #"GET https://user:pw@api.example.test/detail?qttoken=secret123&ssionid=abc Cookie: sessionid=s999 {"密钥":"k888","password":"p777"}"#)
        let lines = log.readStoredLines()
        let line = try XCTUnwrap(lines.last)

        XCTAssertTrue(line.contains("https://api.example.test/detail?<redacted>"), line)
        for secret in ["user:pw", "secret123", "abc", "s999", "k888", "p777"] {
            XCTAssertFalse(line.contains(secret), line)
        }

        // Privacy lock drops debug traces and masks payloads for non-debug logs.
        log.setPrivacyLocked(true)
        log.debug(.reader, "locked-debug-should-not-write")
        log.error(.reader, "book-title-secret-failure")
        let afterLock = log.readStoredLines()
        XCTAssertFalse(afterLock.contains { $0.contains("locked-debug-should-not-write") })
        XCTAssertFalse(afterLock.contains { $0.contains("book-title-secret-failure") })
        XCTAssertTrue(afterLock.last?.contains("[隐私锁已锁定：细节已隐藏]") == true)
    }

    func testLogRotationCapsDiskAndClearRemovesAllFiles() throws {
        let suite = "DiagnosticRotate.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DiagRotate-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = AppDiagnosticLog(directory: dir, defaults: defaults, maxFileBytes: 1200, maxArchivedFiles: 2)
        log.isDetailedLoggingEnabled = true

        for i in 0..<80 {
            log.debug(.download, "task-event-\(i)-" + String(repeating: "x", count: 40))
        }
        log.flush()

        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertLessThanOrEqual(files.count, 3)
        XCTAssertGreaterThan(log.totalLogBytes(), 0)
        XCTAssertLessThanOrEqual(log.totalLogBytes(), 5000)

        let export = log.buildDiagnosticExport(
            sourceCount: 5,
            enabledSourceCount: 3,
            bookCount: 12,
            downloadTaskCount: 1,
            webDAVSummary: "已配置/自动同步开"
        )
        XCTAssertTrue(export.contains("持续详细日志（开启）"))
        XCTAssertTrue(export.contains("书源: 3/5 启用"))

        log.clearLogs()
        XCTAssertEqual(log.totalLogBytes(), 0)
        XCTAssertTrue(log.readStoredLines().isEmpty)
    }

    func testSanitizerBoundsOversizedPayloadsBeforeRegexPasses() {
        let huge = String(repeating: "https://example.test/page?qttoken=secret123&k=v ", count: 3000)
        let cleaned = AppDiagnosticLog.sanitize(huge)
        XCTAssertLessThanOrEqual(cleaned.count, 600)
        XCTAssertFalse(cleaned.contains("secret123"))
        XCTAssertTrue(cleaned.contains("https://example.test/page?<redacted>"))
    }
}
