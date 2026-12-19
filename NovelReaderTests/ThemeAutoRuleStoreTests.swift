import Foundation
import Testing
@testable import NovelReader

@Suite("ThemeAutoRuleStoreTests")
struct ThemeAutoRuleStoreTests {

    @Test("优先级裁决：单书固定主题 > 书籍题材规则 > 时段规则 > 环境规则")
    func resolutionPrecedence() {
        let genreRule = ThemeAutoRule(
            triggerKind: .bookGenreKeyword("仙侠/武侠/古言"),
            targetThemePackID: "pack-pine",
            priority: 10
        )
        let timeRule = ThemeAutoRule(
            triggerKind: .timeWindow(startHour: 21, endHour: 7),
            targetThemePackID: "pack-night",
            priority: 50
        )
        let darkRule = ThemeAutoRule(
            triggerKind: .darkMode(true),
            targetThemePackID: "pack-dark",
            priority: 100
        )
        let available: Set<String> = ["pack-perbook", "pack-pine", "pack-night", "pack-dark"]

        // 1. Per-book binding wins over everything
        let r1 = ThemeAutoRuleEvaluator.resolve(
            perBookThemePackID: "pack-perbook",
            bookTitle: "仙侠问道",
            shelfGroup: "",
            intro: "",
            hour: 23,
            isDarkMode: true,
            rules: [genreRule, timeRule, darkRule],
            availablePackIDs: available
        )
        #expect(r1?.targetPackID == "pack-perbook")
        #expect(r1?.source == .perBookBinding)

        // 2. Genre keyword beats time window & dark mode even with lower numeric priority
        let r2 = ThemeAutoRuleEvaluator.resolve(
            perBookThemePackID: nil,
            bookTitle: "凡人修仙传",
            shelfGroup: "仙侠",
            intro: "",
            hour: 23,
            isDarkMode: true,
            rules: [genreRule, timeRule, darkRule],
            availablePackIDs: available
        )
        #expect(r2?.targetPackID == "pack-pine")
        #expect(r2?.source == .genreRule(genreRule.id))

        // 3. Time window beats dark mode when genre does not match
        let r3 = ThemeAutoRuleEvaluator.resolve(
            perBookThemePackID: nil,
            bookTitle: "三体",
            shelfGroup: "科幻",
            intro: "",
            hour: 23,
            isDarkMode: true,
            rules: [genreRule, timeRule, darkRule],
            availablePackIDs: available
        )
        #expect(r3?.targetPackID == "pack-night")
        #expect(r3?.source == .timeWindowRule(timeRule.id))
    }

    @Test("进入阅读器自动应用题材主题，退出阅读器正确还原")
    @MainActor
    func enterAndExitReaderRestoresPreviousPack() {
        let suiteName = "test.themeAutoRule.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = ThemeManager(defaults: defaults)
        let store = ThemeAutoRuleStore(defaults: defaults)
        let builtInIDs = manager.allPacks.map(\.id)
        guard builtInIDs.count >= 2 else { return }

        let initialReaderPack = builtInIDs[0]
        let genreTargetPack = builtInIDs[1]
        manager.selectReaderPack(initialReaderPack)

        store.addRule(ThemeAutoRule(
            triggerKind: .bookGenreKeyword("仙侠"),
            targetThemePackID: genreTargetPack,
            priority: 20
        ))

        let bookID = UUID()
        let matched = store.enterReader(
            bookID: bookID,
            bookTitle: "青云仙侠录",
            shelfGroup: "",
            intro: "",
            isDarkMode: false,
            themeManager: manager
        )
        #expect(matched?.targetPackID == genreTargetPack)
        #expect(manager.readerPack?.id == genreTargetPack)
        // Persisted global readerPackID must stay untouched so unexpected termination never corrupts preferences
        #expect(manager.readerPackID == initialReaderPack)

        store.exitReader(bookID: bookID, themeManager: manager)
        #expect(manager.readerPack?.id == initialReaderPack)
        #expect(manager.ephemeralAutoReaderPackID == nil)
    }
}
