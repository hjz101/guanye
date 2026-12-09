import AppIntents
import Foundation
import UIKit

/// Shortcuts/Siri: resume the last book. Navigation goes through the app's guarded deep-link ingress.
struct ResumeReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "继续阅读"
    static let description = IntentDescription("打开最近阅读的书籍，隐私锁激活时会先要求解锁")

    static var parameterSummary: some ParameterSummary {
        Summary("继续阅读最近一本书")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let bookID = RecentBookBridge.recentBookID else {
            return .result(dialog: "还没有最近阅读的书籍")
        }
        try? await OpenURLIntent(AppIntentRoute.openBook(id: bookID)).perform()
        return .result(dialog: "正在打开最近阅读的书籍")
    }
}

/// Siri: continue the current audiobook.
struct ResumeListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "继续听书"
    static let description = IntentDescription("打开听书播放器，隐私锁激活时会先要求解锁")

    static var parameterSummary: some ParameterSummary {
        Summary("继续听书")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try? await OpenURLIntent(AppIntentRoute.resumeAudio()).perform()
        return .result(dialog: "正在打开听书播放器")
    }
}

/// Siri: switch between the paper and walnut appearances.
struct ToggleAppearanceIntent: AppIntent {
    static let title: LocalizedStringResource = "切换日夜外观"
    static let description = IntentDescription("在暖亚麻与胡桃木外观之间切换")

    @Parameter(title: "目标外观", description: "选择浅色或深色；留空则按当前外观反转")
    var target: AppearanceTarget?

    enum AppearanceTarget: String, AppEnum {
        case light = "浅色"
        case dark = "深色"

        static var typeDisplayRepresentation: TypeDisplayRepresentation { "外观" }
        static var caseDisplayRepresentations: [AppearanceTarget: DisplayRepresentation] {
            [.light: "浅色", .dark: "深色"]
        }
    }

    static var parameterSummary: some ParameterSummary {
        Summary("切换日夜外观\(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let isDark: Bool
        if let target {
            isDark = (target == ToggleAppearanceIntent.AppearanceTarget.dark)
        } else {
            // Toggle: prefer global appearance override, then persisted reader theme, then current system trait.
            let storedAppearance = UserDefaults.standard.string(forKey: "theme.appearanceMode")
            let currentlyDark: Bool
            if storedAppearance == AppAppearanceMode.dark.rawValue {
                currentlyDark = true
            } else if storedAppearance == AppAppearanceMode.light.rawValue {
                currentlyDark = false
            } else if let storedTheme = UserDefaults.standard.string(forKey: "reader.theme").flatMap(ReaderTheme.init(rawValue:)) {
                currentlyDark = storedTheme.isDark
            } else {
                currentlyDark = UITraitCollection.current.userInterfaceStyle == UIUserInterfaceStyle.dark
            }
            isDark = !currentlyDark
        }
        try? await OpenURLIntent(AppIntentRoute.toggleAppearance(isDark: isDark)).perform()
        return .result(dialog: isDark ? "已切换到胡桃木外观" : "已切换到暖亚麻外观")
    }
}

/// Registers all three intents with the Shortcuts app.
struct GuanyeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeReadingIntent(),
            phrases: ["用\(.applicationName)继续阅读", "\(.applicationName)继续看书"],
            shortTitle: "继续阅读",
            systemImageName: "book.closed"
        )
        AppShortcut(
            intent: ResumeListeningIntent(),
            phrases: ["用\(.applicationName)继续听书"],
            shortTitle: "继续听书",
            systemImageName: "headphones"
        )
        AppShortcut(
            intent: ToggleAppearanceIntent(),
            phrases: ["用\(.applicationName)切换日夜"],
            shortTitle: "切换日夜",
            systemImageName: "moon.circle"
        )
    }
}
