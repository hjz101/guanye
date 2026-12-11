import AppIntents
import SwiftUI
import WidgetKit

// MARK: - iOS Control Center / Lock Screen Quick Controls

struct ContinueReadingControlWidget: ControlWidget {
    static let kind = "com.novelreader.control.continueReading"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlResumeReadingIntent()) {
                Label("继续阅读", systemImage: "book.pages.fill")
            }
        }
        .displayName("观页 · 继续阅读")
        .description("一键回到最近阅读的章节。")
    }
}

struct ContinueListeningControlWidget: ControlWidget {
    static let kind = "com.novelreader.control.continueListening"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlResumeListeningIntent()) {
                Label("一键听书", systemImage: "headphones")
            }
        }
        .displayName("观页 · 一键听书")
        .description("直接打开有声书或语音朗读播放器。")
    }
}

struct ToggleNightModeControlWidget: ControlWidget {
    static let kind = "com.novelreader.control.toggleNight"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlToggleNightModeIntent()) {
                Label("日夜护眼", systemImage: "moon.stars.fill")
            }
        }
        .displayName("观页 · 日夜护眼")
        .description("快速切换宣纸日间与夜间护眼模式。")
    }
}
