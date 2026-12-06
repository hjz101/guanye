import SwiftUI
import XCTest
@testable import NovelReader

@MainActor
final class ThemeScheduleLifecycleTests: XCTestCase {
    func testForegroundCrossesBothScheduleBoundariesAndRepeatedActiveDoesNotDuplicateSleeps() async throws {
        let fixture = Fixture(hour: 21, minute: 59, second: 59)
        defer { fixture.cleanup() }
        let manager = fixture.manager
        manager.setApplicationActive(true)
        await settle()
        XCTAssertEqual(fixture.clock.waits.count, 1)
        XCTAssertEqual(manager.effectivePack(for: .light, at: fixture.clock.now).id, manager.dayPackID)
        XCTAssertEqual(manager.effectivePreferredColorScheme, .light)
        manager.setApplicationActive(true)
        await settle()
        XCTAssertEqual(fixture.clock.waits.count, 1)
        let tick = manager.scheduleTick
        fixture.clock.advance(to: fixture.date(hour: 22, minute: 0), waking: 0)
        await settle()
        XCTAssertGreaterThan(manager.scheduleTick, tick, "Foreground must invalidate observed appearance at the boundary")
        XCTAssertEqual(manager.effectivePack(for: .light, at: fixture.clock.now).id, manager.nightPackID)
        XCTAssertEqual(manager.effectivePreferredColorScheme, .dark)
        let nightTick = manager.scheduleTick
        fixture.clock.advance(to: fixture.date(hour: 7, minute: 0), waking: 1)
        await settle()
        XCTAssertGreaterThan(manager.scheduleTick, nightTick)
        XCTAssertEqual(manager.effectivePack(for: .dark, at: fixture.clock.now).id, manager.dayPackID)
        XCTAssertEqual(manager.effectivePreferredColorScheme, .light)
        manager.setApplicationActive(false)
        fixture.clock.wakeAll()
        await settle()
    }

    func testBackgroundAndDisabledScheduleIgnoreLateWakeAndResumeCalibratesImmediately() async throws {
        let fixture = Fixture(hour: 21, minute: 59, second: 59)
        defer { fixture.cleanup() }
        let manager = fixture.manager
        manager.setApplicationActive(true)
        await settle()
        manager.setApplicationActive(false)
        let backgroundTick = manager.scheduleTick
        fixture.clock.advance(to: fixture.date(hour: 22, minute: 1), waking: 0)
        await settle()
        XCTAssertEqual(manager.scheduleTick, backgroundTick)
        XCTAssertEqual(fixture.clock.waits.count, 1)
        manager.setApplicationActive(true)
        XCTAssertGreaterThan(manager.scheduleTick, backgroundTick)
        await settle()
        XCTAssertEqual(fixture.clock.waits.count, 2)
        manager.useScheduledDayNight = false
        let disabledTick = manager.scheduleTick
        fixture.clock.advance(to: fixture.date(hour: 22, minute: 2), waking: 1)
        await settle()
        XCTAssertEqual(manager.scheduleTick, disabledTick)
        XCTAssertEqual(fixture.clock.waits.count, 2)
        manager.useScheduledDayNight = true
        await settle()
        XCTAssertEqual(fixture.clock.waits.count, 3)
        manager.autoSwitchDayNightPacks = false
        let autoDisabledTick = manager.scheduleTick
        fixture.clock.advance(to: fixture.date(hour: 22, minute: 3), waking: 2)
        await settle()
        XCTAssertEqual(manager.scheduleTick, autoDisabledTick)
        XCTAssertEqual(fixture.clock.waits.count, 3)
        manager.setApplicationActive(false)
        fixture.clock.wakeAll()
    }

    func testDisabledAndBackgroundManagersDoNotStartPeriodicWork() async {
        let fixture = Fixture(hour: 12, minute: 0, second: 0)
        defer { fixture.cleanup() }
        fixture.manager.autoSwitchDayNightPacks = false
        fixture.manager.setApplicationActive(true)
        await settle()
        XCTAssertTrue(fixture.clock.waits.isEmpty)
        fixture.manager.setApplicationActive(false)
        fixture.manager.autoSwitchDayNightPacks = true
        await settle()
        XCTAssertTrue(fixture.clock.waits.isEmpty)
    }

    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    @MainActor private final class Clock {
        var now: Date
        var waits: [CheckedContinuation<Void, Never>?] = []
        init(now: Date) { self.now = now }
        func sleep(_ nanoseconds: UInt64) async {
            await withCheckedContinuation { waits.append($0) }
        }
        func advance(to date: Date, waking index: Int) {
            now = date
            guard waits.indices.contains(index) else { return }
            waits[index]?.resume()
            waits[index] = nil
        }
        func wakeAll() {
            for index in waits.indices { waits[index]?.resume(); waits[index] = nil }
        }
    }

    @MainActor private final class Fixture {
        let suite = "test.theme.clock." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let clock: Clock
        let manager: ThemeManager
        init(hour: Int, minute: Int, second: Int) {
            let calendar = Calendar.current
            let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: hour, minute: minute, second: second))!
            clock = Clock(now: now)
            let clock = clock
            manager = ThemeManager(
                defaults: UserDefaults(suiteName: suite)!, storageDirectory: directory,
                scheduleNow: { clock.now }, scheduleSleep: { await clock.sleep($0) }
            )
            manager.autoSwitchDayNightPacks = true
            manager.useScheduledDayNight = true
            manager.dayPackID = "builtin.celadonBamboo"
            manager.nightPackID = "builtin.pineSmokeNight"
        }
        func date(hour: Int, minute: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: hour, minute: minute))!
        }
        func cleanup() {
            manager.setApplicationActive(false)
            clock.wakeAll()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
