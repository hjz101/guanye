import Foundation
import SwiftUI

enum IPadMenuCommandNotification {
    static let importBook = Notification.Name("NovelReader.IPadMenu.importBook")
    static let refreshBookshelf = Notification.Name("NovelReader.IPadMenu.refreshBookshelf")
}

/// iPadOS top Menu Bar commands (`.commands`) exposing library, layout, and appearance actions
/// with hardware-keyboard discoverability when holding ⌘ or swiping down the system menu bar.
struct GuanyeIPadCommands: Commands {
    let settings: ReaderSettingsStore
    let themeManager: ThemeManager

    var body: some Commands {
        CommandMenu("书房") {
            Button("导入本地书籍…") {
                NotificationCenter.default.post(name: IPadMenuCommandNotification.importBook, object: nil)
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("检查在线书籍更新") {
                NotificationCenter.default.post(name: IPadMenuCommandNotification.refreshBookshelf, object: nil)
            }
            .keyboardShortcut("r", modifiers: .command)

            Divider()

            Menu("书架视图样式") {
                ForEach([BookshelfLayoutMode.woodenPlank, .spine3D, .kaleidoscope, .grid, .list]) { mode in
                    Button {
                        settings.shelfLayoutMode = mode
                    } label: {
                        if settings.shelfLayoutMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }
        }

        CommandMenu("外观") {
            Button("切换浅色 / 深色模式") {
                switch themeManager.appearanceMode {
                case .dark:
                    themeManager.appearanceMode = .light
                case .light, .system:
                    themeManager.appearanceMode = .dark
                }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Divider()

            Menu("iPad 宽屏导航样式") {
                ForEach(IPadNavigationStyle.allCases) { style in
                    Button {
                        settings.ipadNavigationStyle = style
                    } label: {
                        if settings.ipadNavigationStyle == style {
                            Label(style.displayName, systemImage: "checkmark")
                        } else {
                            Text(style.displayName)
                        }
                    }
                }
            }

            Menu("宽屏单栏阅读行宽") {
                ForEach(ReaderSingleColumnWidthMode.allCases) { mode in
                    Button {
                        settings.readerSingleColumnWidthMode = mode
                    } label: {
                        if settings.readerSingleColumnWidthMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }
        }
    }
}
