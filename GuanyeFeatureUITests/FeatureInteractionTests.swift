import XCTest

final class FeatureInteractionTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTXTRepairPreviewResolutionAndApplyInBothAppearances() throws {
        for appearance in ["Light", "Dark"] {
            let app = launch(appearance)
            app.staticTexts["目录验收书"].firstMatch.press(forDuration: 1)
            app.buttons["修复目录"].tap()
            XCTAssertTrue(app.buttons["toc-preview"].waitForExistence(timeout: 5))
            capture(app, "toc-empty-\(appearance)")
            app.buttons["toc-preview"].tap()
            let issue = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'toc-issue-'")).firstMatch
            XCTAssertTrue(issue.waitForExistence(timeout: 10))
            capture(app, "toc-preview-\(appearance)")
            issue.tap()
            XCTAssertTrue(app.staticTexts["确认标记位置"].waitForExistence(timeout: 5))
            capture(app, "toc-resolution-\(appearance)")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH '确认为正文位置'" )).firstMatch.tap()
            let apply = app.buttons["toc-apply"]
            for _ in 0..<6 where !apply.isHittable { app.swipeUp() }
            XCTAssertTrue(apply.isEnabled)
            apply.tap()
            app.buttons["应用修复"].tap()
            XCTAssertTrue(app.staticTexts["书架"].firstMatch.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testGoalsSaveCalendarHistoryAndDayDetailInBothAppearances() throws {
        for appearance in ["Light", "Dark"] {
            let app = launch(appearance)
            app.buttons["阅读手账"].tap()
            let settings = app.buttons["goals-settings"]
            for _ in 0..<6 where !settings.isHittable { app.swipeUp() }
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            XCTAssertTrue(settings.isHittable)
            capture(app, "journal-\(appearance)")
            settings.tap()
            XCTAssertTrue(app.buttons["goal-save"].waitForExistence(timeout: 5))
            capture(app, "goals-settings-\(appearance)")
            let reading = app.steppers["goal-reading-minutes"]
            reading.buttons["goal-reading-minutes-Increment"].tap()
            setSwitch(app.switches["goal-listening-toggle"], enabled: false)
            app.buttons["goal-save"].tap()
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["目标已关闭"].waitForExistence(timeout: 3))
            settings.tap()
            XCTAssertTrue(reading.waitForExistence(timeout: 3))
            XCTAssertEqual(reading.value as? String, "35")
            setSwitch(app.switches["goal-listening-toggle"], enabled: true)
            app.buttons["goal-save"].tap()
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            capture(app, "journal-saved-\(appearance)")
            let today = DateFormatter()
            today.dateFormat = "yyyy-MM-dd"
            let todayButton = app.buttons["goal-day-" + today.string(from: Date())]
            for _ in 0..<4 where !todayButton.isHittable { app.swipeUp() }
            todayButton.tap()
            XCTAssertTrue(app.staticTexts["旧版未区分书目"].waitForExistence(timeout: 3))
            capture(app, "day-detail-populated-\(appearance)")
            app.buttons["完成"].tap()
            let prevMonth = app.buttons["goals-previous-month"]
            for _ in 0..<4 where !prevMonth.isHittable { app.swipeUp() }
            prevMonth.tap()
            capture(app, "calendar-history-\(appearance)")
            let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'goal-day-'" )).firstMatch
            for _ in 0..<4 where !day.isHittable { app.swipeUp() }
            day.tap()
            XCTAssertTrue(app.staticTexts["这一天的书房"].waitForExistence(timeout: 5))
            capture(app, "day-detail-empty-\(appearance)")
            app.buttons["完成"].tap()
            app.terminate()
        }
    }

    func testGeneratedDestinationsAreVisibleAndAllMustBeConfirmedBeforeApplyInBothAppearances() throws {
        for appearance in ["Light", "Dark"] {
            let app = launch(appearance, generatedDestination: true)
            app.staticTexts["目录验收书"].firstMatch.press(forDuration: 1)
            app.buttons["修复目录"].tap()
            XCTAssertTrue(app.buttons["toc-preview"].waitForExistence(timeout: 5))
            app.buttons["toc-rule"].tap()
            app.buttons["自定义正则"].tap()
            app.textFields["toc-expression"].tap()
            app.textFields["toc-expression"].typeText("^Part [AB]$\n")
            app.buttons["toc-preview"].tap()
            let count = app.staticTexts["toc-unresolved-count"]
            XCTAssertTrue(count.waitForExistence(timeout: 10))
            XCTAssertEqual(count.label, "疑难定位 · 待确认 4 项")
            let issues = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'toc-issue-'"))
            XCTAssertEqual(issues.count, 4)
            capture(app, "i01-destination-preview-\(appearance)")
            let apply = app.buttons["toc-apply"]
            XCTAssertFalse(apply.isEnabled)
            let recordIDs = ["progress",
                "bookmark:00000000-0000-0000-0000-000000000001",
                "bookmark:00000000-0000-0000-0000-000000000002",
                "note:00000000-0000-0000-0000-000000000003"]
            for (index, id) in recordIDs.enumerated() {
                let issue = app.buttons["toc-issue-" + id]
                // Issues are visited in document order. Scroll toward the
                // next row; dragging down at the top dismisses this sheet.
                for _ in 0..<8 where !issue.isHittable { app.swipeUp() }
                XCTAssertTrue(issue.isHittable)
                issue.tap()
                XCTAssertTrue(app.staticTexts["确认标记位置"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["新目录中原位置的正文已被净化替换、移除或无法转换，请手动选择新章节与段落。"].exists)
                if index == 2 {
                    XCTAssertTrue(app.segmentedControls["toc-resolution-kind"].buttons["朗读段落"].isSelected)
                }
                app.buttons["toc-resolution-chapter"].tap()
                app.buttons["Part B"].tap()
                let generated = app.buttons["toc-manual-1-0"]
                XCTAssertTrue(generated.waitForExistence(timeout: 3))
                XCTAssertTrue(generated.label.contains("全新正文"))
                capture(app, "i01-resolve-\(index)-\(appearance)")
                generated.tap()
                XCTAssertTrue(generated.waitForNonExistence(timeout: 3))
                XCTAssertEqual(count.label, "疑难定位 · 待确认 \(3 - index) 项")
                XCTAssertEqual(apply.isEnabled, index == 3)
            }
            for _ in 0..<8 where !apply.isHittable { app.swipeUp() }
            XCTAssertTrue(apply.isHittable)
            capture(app, "i01-all-confirmed-\(appearance)")
            apply.tap()
            app.buttons["应用修复"].tap()
            XCTAssertTrue(app.staticTexts["书架"].firstMatch.waitForExistence(timeout: 5))
            app.staticTexts["目录验收书"].firstMatch.press(forDuration: 1)
            app.buttons["修复目录"].tap()
            XCTAssertTrue(app.textFields["toc-expression"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.textFields["toc-expression"].value as? String, "^Part [AB]$")
            capture(app, "i01-applied-rule-\(appearance)")
            app.terminate()
        }
    }

    func testEmptyJournalAndUnconfiguredGoalsInBothAppearances() throws {
        for appearance in ["Light", "Dark"] {
            let app = launch(appearance, empty: true)
            app.buttons["阅读手账"].tap()
            XCTAssertTrue(app.staticTexts["未设置目标"].firstMatch.waitForExistence(timeout: 5))
            capture(app, "journal-empty-\(appearance)")
            let empty = app.staticTexts["还没有阅读足迹，开始看书或听书后会记录在这里。"]
            for _ in 0..<4 where !empty.isHittable { app.swipeUp() }
            XCTAssertTrue(empty.isHittable)
            capture(app, "calendar-empty-\(appearance)")
            app.terminate()
        }
    }

    func testPendingTXTRecoveryRetainsMismatchAndEmptyStateInBothAppearances() throws {
        for appearance in ["Light", "Dark"] {
            for pending in [false, true] {
                let app = launch(appearance, pending: pending)
                app.buttons["设置"].tap()
                let cloudHub = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '云同步与传书存储'")).firstMatch
                for _ in 0..<6 where !cloudHub.isHittable { app.swipeUp() }
                XCTAssertTrue(cloudHub.waitForExistence(timeout: 5))
                XCTAssertTrue(cloudHub.isHittable)
                cloudHub.tap()
                let webDAV = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'WebDAV'")).firstMatch
                for _ in 0..<6 where !webDAV.isHittable { app.swipeUp() }
                XCTAssertTrue(webDAV.waitForExistence(timeout: 5))
                XCTAssertTrue(webDAV.isHittable)
                webDAV.tap()
                let recovery = app.buttons.matching(NSPredicate(format: "label CONTAINS 'TXT 定位恢复'")).firstMatch
                for _ in 0..<6 where !recovery.isHittable { app.swipeUp() }
                XCTAssertTrue(recovery.waitForExistence(timeout: 5))
                XCTAssertTrue(recovery.isHittable)
                recovery.tap()
                XCTAssertTrue(app.staticTexts["待恢复定位"].waitForExistence(timeout: 5))
                waitForStableLayout(app.staticTexts["待恢复定位"], in: app)
                XCTAssertTrue(app.buttons["发现"].waitForNonExistence(timeout: 3))
                if pending {
                    XCTAssertTrue(app.staticTexts["旧书签需明确含义"].waitForExistence(timeout: 3))
                    capture(app, "pending-records-\(appearance)")
                    let retry = app.buttons["核对目录并恢复"]
                    for _ in 0..<4 where !retry.isHittable { app.swipeUp() }
                    retry.tap()
                    let retained = app.staticTexts["当前原文件或目录仍不同，请先导入正确原文件并使用相同分章规则。待恢复记录已保留。"]
                    XCTAssertTrue(retained.waitForExistence(timeout: 3))
                    XCTAssertTrue(app.staticTexts["旧书签需明确含义"].exists)
                    capture(app, "pending-mismatch-retained-\(appearance)")
                } else {
                    XCTAssertTrue(app.staticTexts["暂无待恢复的 TXT 定位记录。"].waitForExistence(timeout: 3))
                    capture(app, "pending-empty-\(appearance)")
                }
                app.terminate()
            }
        }
    }

    private func launch(_ appearance: String, empty: Bool = false, pending: Bool = false, generatedDestination: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--feature-ui-fixture", "-theme.appearanceMode", appearance.lowercased(), "-theme.autoSwitchDayNightPacks", "NO"]
        if empty { app.launchArguments.append("--feature-ui-empty") }
        if pending { app.launchArguments.append("--feature-ui-pending") }
        if generatedDestination { app.launchArguments.append("--feature-ui-generated-destination") }
        app.launch()
        XCTAssertTrue(app.staticTexts["目录验收书"].firstMatch.waitForExistence(timeout: 8))
        return app
    }
    private func setSwitch(_ element: XCUIElement, enabled: Bool) {
        // SwiftUI exposes the entire Form row as a switch. Its center lands
        // in the label; tap the visible control at the trailing edge.
        let value = enabled ? "1" : "0"
        if element.value as? String != value {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        XCTAssertEqual(element.value as? String, value)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForStableLayout(_ element: XCUIElement, in app: XCUIApplication) {
        var previous = CGRect.null
        var stableSamples = 0
        let settled = NSPredicate { _, _ in
            let frame = element.frame
            stableSamples = frame == previous ? stableSamples + 1 : 0
            previous = frame
            return element.isHittable && frame.minX < 40
                && frame.maxX <= app.frame.width && stableSamples >= 3
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: element)], timeout: 12), .completed)
    }
}
