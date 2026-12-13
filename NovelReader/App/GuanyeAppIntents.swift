import AppIntents
import Foundation
import UIKit

/// In-process @MainActor relay delivering Siri / Shortcuts `AppIntentRoute` URLs to `MainTabView`'s
/// privacy-guarded `DeepLinkIngress` when `openAppWhenRun = true` foregrounds the app.
@MainActor
final class AppIntentRouteRelay {
    static let shared = AppIntentRouteRelay()
    static let didEnqueueRoute = Notification.Name("NovelReader.AppIntentRouteRelay.didEnqueueRoute")

    private var pendingURLs: [URL] = []

    func enqueue(_ url: URL) {
        pendingURLs.append(url)
        if self === Self.shared {
            NotificationCenter.default.post(name: Self.didEnqueueRoute, object: nil)
        }
    }

    func drain() -> [URL] {
        guard !pendingURLs.isEmpty else { return [] }
        let urls = pendingURLs
        pendingURLs.removeAll()
        return urls
    }
}

/// Shortcuts/Siri: resume the last book. Navigation goes through the app's guarded deep-link ingress.
struct ResumeReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "继续阅读"
    static let description = IntentDescription("打开最近阅读的书籍，隐私锁激活时会先要求解锁")
    static let openAppWhenRun: Bool = true

    static var parameterSummary: some ParameterSummary {
        Summary("继续阅读最近一本书")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let bookID = RecentBookBridge.recentBookID else {
            return .result(dialog: "还没有最近阅读的书籍")
        }
        AppIntentRouteRelay.shared.enqueue(AppIntentRoute.openBook(id: bookID))
        return .result(dialog: "正在打开最近阅读的书籍")
    }
}

/// Siri: continue the current audiobook.
struct ResumeListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "继续听书"
    static let description = IntentDescription("打开听书播放器，隐私锁激活时会先要求解锁")
    static let openAppWhenRun: Bool = true

    static var parameterSummary: some ParameterSummary {
        Summary("继续听书")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppIntentRouteRelay.shared.enqueue(AppIntentRoute.resumeAudio())
        return .result(dialog: "正在打开听书播放器")
    }
}

/// Siri: switch between the paper and walnut appearances.
struct ToggleAppearanceIntent: AppIntent {
    static let title: LocalizedStringResource = "切换日夜外观"
    static let description = IntentDescription("在暖亚麻与胡桃木外观之间切换")
    static let openAppWhenRun: Bool = true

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
    func perform() async throws -> some IntentResult & ProvidesDialog {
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
        AppIntentRouteRelay.shared.enqueue(AppIntentRoute.toggleAppearance(isDark: isDark))
        return .result(dialog: isDark ? "已切换到胡桃木外观" : "已切换到暖亚麻外观")
    }
}

/// Siri / Shortcuts: bedtime listening with automatic sleep timer.
struct BedtimeListenIntent: AppIntent {
    static let title: LocalizedStringResource = "睡前定时听书"
    static let description = IntentDescription("打开观页听书播放器并自动开启定时关闭")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "定时分钟数", default: 30)
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("睡前听书 \(\.$minutes) 分钟")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let clamped = max(5, min(180, minutes))
        if let url = URL(string: "guanye://audio?sleepMinutes=\(clamped)") {
            AppIntentRouteRelay.shared.enqueue(url)
        }
        return .result(dialog: "正在为你开启 \(clamped) 分钟睡前听书")
    }
}

/// Siri / Shortcuts: open the cross-book notes & highlights hub.
struct OpenNotesHubIntent: AppIntent {
    static let title: LocalizedStringResource = "打开书摘中心"
    static let description = IntentDescription("直达观页跨书摘录与批注中心")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let url = URL(string: "guanye://notes") {
            AppIntentRouteRelay.shared.enqueue(url)
        }
        return .result(dialog: "正在打开书房摘录与批注中心")
    }
}

/// Siri / Shortcuts: open the foreign vocabulary notebook.
struct OpenVocabularyIntent: AppIntent {
    static let title: LocalizedStringResource = "打开外文生词本"
    static let description = IntentDescription("快速复习或查询观页外文生词本")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let url = URL(string: "guanye://vocabulary") {
            AppIntentRouteRelay.shared.enqueue(url)
        }
        return .result(dialog: "正在打开外文生词本")
    }
}

/// Registers Guanye intents with the iOS Shortcuts app and Siri.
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
            intent: BedtimeListenIntent(),
            phrases: ["用\(.applicationName)睡前听书", "\(.applicationName)定时听书"],
            shortTitle: "睡前定时听书",
            systemImageName: "moon.zzz.fill"
        )
        AppShortcut(
            intent: OpenNotesHubIntent(),
            phrases: ["用\(.applicationName)打开书摘中心", "查看\(.applicationName)书摘"],
            shortTitle: "打开书摘中心",
            systemImageName: "highlighter"
        )
        AppShortcut(
            intent: OpenVocabularyIntent(),
            phrases: ["用\(.applicationName)打开生词本", "复习\(.applicationName)生词"],
            shortTitle: "打开生词本",
            systemImageName: "character.book.closed"
        )
        AppShortcut(
            intent: ToggleAppearanceIntent(),
            phrases: ["用\(.applicationName)切换日夜"],
            shortTitle: "切换日夜",
            systemImageName: "moon.circle"
        )
    }
}
