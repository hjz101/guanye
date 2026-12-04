import Foundation
import Testing
import UIKit
@testable import NovelReader

struct ThemePackTests {
    @Test @MainActor func themeManagerDuplicatePersistExportAndImportRoundTrip() throws {
        let suiteName = "test.theme.manager.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemePackTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        #expect(manager.allPacks.count == 3)

        var custom = manager.duplicatePack(ThemePack.builtInPacks[0], name: "长安夜雨主题")
        custom.chrome.accentHex = "#2A6F5B"
        custom.chrome.cardCornerRadius = 14
        custom.chrome.cardOpacity = 0.85
        custom.chapterTitle.alignment = .center
        custom.chapterTitle.decoration = .doubleBookLine
        custom.commentStyle.bubbleStyle = .capsule
        custom.commentStyle.bubbleCornerRadius = 9
        custom.commentStyle.godCommentStyle = .classicBox
        manager.updatePack(custom)

        // Reload in a fresh ThemeManager instance to verify disk persistence
        let reloaded = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        #expect(reloaded.customPacks.count == 1)
        #expect(reloaded.activePack.name == "长安夜雨主题")
        #expect(reloaded.activePack.chapterTitle.decoration == .doubleBookLine)
        #expect(reloaded.activePack.commentStyle.bubbleStyle == .capsule)

        let palette = reloaded.resolvedPalette(colorScheme: .light)
        #expect(palette.cardCornerRadius == 14)
        #expect(abs(palette.cardOpacity - 0.85) < 0.001)

        // JSON Export -> Import round-trip
        let exportedData = try reloaded.exportPackJSON(reloaded.activePack)
        let imported = try reloaded.importPackJSON(exportedData)
        #expect(imported.id != custom.id)
        #expect(imported.name == "长安夜雨主题")
        #expect(imported.commentStyle.godCommentStyle == .classicBox)
        #expect(reloaded.customPacks.count == 2)
    }

    @Test func paginatorAppliesCustomChapterTitleAndCommentBubbleStyles() {
        let titleStyle = ChapterTitleThemeConfig(
            alignment: .center,
            sizeDelta: 8,
            colorHex: "#8B2500",
            decoration: .cinnabarStamp,
            bottomSpacing: 24
        )
        let commentStyle = CommentStyleThemeConfig(
            bubbleStyle: .capsule,
            bubbleFillHex: "#FCE8E6",
            bubbleTextHex: "#B83D2B",
            bubbleBorderHex: "#B83D2B",
            bubbleCornerRadius: 8,
            godCommentStyle: .tintedCard
        )
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper,
            chapterTitleStyle: titleStyle,
            commentStyle: commentStyle
        )
        let bundle = MockCustomAPIProvider.comments(bookID: "mock-changan", chapterIndex: 0)
        let attr = TextPaginator.buildAttributedChapter(
            title: "第一章 朱雀街的灯笼",
            content: "第一段正文。\n第二段正文。\n第三段正文。",
            config: config,
            comments: bundle,
            showComments: true
        )

        #expect(attr.string.hasPrefix("▍ 第一章 朱雀街的灯笼"))

        var foundTitleMark = false
        var foundParagraphBubble = false
        var foundGodBubble = false
        attr.enumerateAttributes(in: NSRange(location: 0, length: attr.length)) { attrs, _, _ in
            if attrs[.novelChapterTitleLine] != nil { foundTitleMark = true }
            if let kind = attrs[.novelCommentBubbleKind] as? String {
                if kind == "paragraph" { foundParagraphBubble = true }
                if kind == "god" { foundGodBubble = true }
            }
        }
        #expect(foundTitleMark)
        #expect(foundParagraphBubble)
        #expect(foundGodBubble)
    }
}
