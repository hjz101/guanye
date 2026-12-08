import CoreGraphics
import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class TapZoneTests: XCTestCase {

    // MARK: - Coordinate mapping

    func testPointMapsToTheRightCellAtEveryBoundary() {
        let size = CGSize(width: 300, height: 600)
        XCTAssertEqual(TapZoneConfiguration.cell(at: .init(x: 0, y: 0), in: size)?.row, 0)
        XCTAssertEqual(TapZoneConfiguration.cell(at: .init(x: 0, y: 0), in: size)?.column, 0)
        XCTAssertEqual(TapZoneConfiguration.cell(at: .init(x: 299, y: 599), in: size)?.row, 2)
        XCTAssertEqual(TapZoneConfiguration.cell(at: .init(x: 299, y: 599), in: size)?.column, 2)
        // Exact thirds belong to the right/bottom cell of the split.
        XCTAssertEqual(TapZoneConfiguration.cell(at: .init(x: 100, y: 200), in: size)?.column, 1)
        XCTAssertEqual(TapZoneConfiguration.cell(at: .init(x: 100, y: 200), in: size)?.row, 1)
    }

    func testOutOfBoundsPointsMapToNilRatherThanTrapping() {
        let size = CGSize(width: 300, height: 600)
        XCTAssertNil(TapZoneConfiguration.cell(at: .init(x: -1, y: 10), in: size))
        XCTAssertNil(TapZoneConfiguration.cell(at: .init(x: 10, y: -1), in: size))
        XCTAssertNil(TapZoneConfiguration.cell(at: .init(x: 300, y: 10), in: size))
        XCTAssertNil(TapZoneConfiguration.cell(at: .init(x: 10, y: 600), in: size))
        XCTAssertNil(TapZoneConfiguration.cell(at: .init(x: 10, y: 10), in: .zero))
    }

    func testOutOfRangeSubscriptReturnsNoAction() {
        let config = TapZonePreset.classic.configuration
        XCTAssertEqual(config[3, 0], .none)
        XCTAssertEqual(config[0, -1], .none)
        XCTAssertEqual(config[Int.max, Int.max], .none)
    }

    // MARK: - Menu guard

    func testEveryPresetHasAMenuCell() {
        for preset in TapZonePreset.allCases {
            XCTAssertTrue(preset.configuration.hasMenu, "\(preset.label) 必须保留呼出菜单")
        }
    }

    func testConfigLosingItsMenuIsRepairedAtBottomMiddle() {
        var config = TapZonePreset.classic.configuration
        for row in 0..<3 {
            for column in 0..<3 {
                if config[row, column] == .toggleHUD { config[row, column] = .nextPage }
            }
        }
        XCTAssertFalse(config.hasMenu)
        let repaired = config.withMenuGuaranteed
        XCTAssertTrue(repaired.hasMenu)
        XCTAssertEqual(repaired[2, 1], .toggleHUD)
        XCTAssertEqual(repaired.actions.filter { $0 == .toggleHUD }.count, 1)
    }

    func testAtLeastOneMenuCellSurvivesAnySingleCellChange() {
        // The editor cycles a cell through all actions; the store guard must keep a menu reachable.
        for preset in TapZonePreset.allCases {
            for row in 0..<3 {
                for column in 0..<3 {
                    var candidate = preset.configuration
                    for action in TapZoneAction.allCases {
                        candidate[row, column] = action
                        let safe = candidate.withMenuGuaranteed
                        XCTAssertTrue(safe.hasMenu, "\(preset.label) \(row),\(column)=\(action.label)")
                    }
                }
            }
        }
    }

    // MARK: - Presets & persistence

    func testPresetsHaveNineActionsWithDistinctLayouts() {
        for preset in TapZonePreset.allCases {
            XCTAssertEqual(preset.configuration.actions.count, 9)
        }
        XCTAssertNotEqual(TapZonePreset.classic.configuration.actions,
                          TapZonePreset.leftHanded.configuration.actions)
        XCTAssertNotEqual(TapZonePreset.classic.configuration.actions,
                          TapZonePreset.vertical.configuration.actions)
        // Vertical paging uses top/bottom rows, not left/right columns.
        let vertical = TapZonePreset.vertical.configuration
        XCTAssertEqual(vertical[0, 0], .previousPage)
        XCTAssertEqual(vertical[2, 2], .nextPage)
    }

    func testConfigRoundTripsThroughJSON() throws {
        let original = TapZonePreset.fullScreenNext.configuration
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TapZoneConfiguration.self, from: data)
        XCTAssertEqual(decoded, original)
    }

    func testUnknownActionFromAnOlderConfigDecodesAsNoneAndGetsMenuGuard() throws {
        let data = Data("[\"next\",\"future_action\",\"menu\",\"next\",\"next\",\"next\",\"next\",\"next\",\"next\"]".utf8)
        let decoded = try JSONDecoder().decode(TapZoneConfiguration.self, from: data)
        XCTAssertEqual(decoded[0, 1], .none)
        XCTAssertTrue(decoded.withMenuGuaranteed.hasMenu)
    }

    func testLegacyLeftHandedLayoutMigratesToTheMatchingGrid() {
        let suite = "test.tapzone.legacy." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(TapPagingLayout.leftHanded.rawValue, forKey: "reader.tapPagingLayout")

        let store = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(store.tapZones, TapZonePreset.leftHanded.configuration)
        // Migration is persisted once so the derived grid is not recomputed every launch.
        XCTAssertNotNil(defaults.data(forKey: "reader.tapZones.v1"))
    }

    func testSettingsPersistCustomGridAndApplyPreset() {
        let suite = "test.tapzone.save." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = ReaderSettingsStore(defaults: defaults)
        var grid = first.tapZones
        XCTAssertTrue(grid.hasMenu)
        // Find a non-menu cell and give it a bookmark action.
        let target = (0, 0)
        grid[target.0, target.1] = .addBookmark
        first.tapZones = grid

        let reopened = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.tapZones[target.0, target.1], .addBookmark)

        reopened.applyTapZonePreset(.vertical)
        XCTAssertEqual(reopened.tapZones, TapZonePreset.vertical.configuration)
        let afterPreset = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(afterPreset.tapZones, TapZonePreset.vertical.configuration)
    }

    // MARK: - Action dispatch

    func testActionDispatchCallsTheRightCallback() {
        var calls: [String] = []
        let actions = TapZoneActions(
            nextPage: { calls.append("next") },
            previousPage: { calls.append("previous") },
            toggleHUD: { calls.append("menu") },
            toggleBookmark: { calls.append("bookmark") },
            toggleTheme: { calls.append("theme") },
            showAICompanion: { calls.append("ai") },
            changeBrightness: { calls.append("brightness:\($0)") }
        )
        for action in TapZoneAction.allCases where action != .none {
            XCTAssertTrue(actions.perform(action))
        }
        XCTAssertEqual(calls, ["next", "previous", "menu", "bookmark", "theme", "ai", "brightness:0.05", "brightness:-0.05"])
        XCTAssertTrue(actions.perform(.none), "无动作格子应消费点击，避免触发旧版翻页或菜单回退")
        XCTAssertEqual(calls.count, 8)
    }
}
