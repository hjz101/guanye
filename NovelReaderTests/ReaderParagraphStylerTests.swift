import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import NovelReader

@MainActor
struct ReaderParagraphStylerTests {
    @Test func unicodeDialogueLiteralRegexAndRuleOrderKeepTheirAttributes() throws {
        let red = "#AB3344", green = "#227744", blue = "#3344AA"
        let rules = [
            HighlightRule(name: "多词", pattern: "铜鱼、铜鱼符|👩🏽‍🚀,e\u{301}", colorHex: red),
            HighlightRule(name: "重叠覆盖", pattern: "铜鱼符", isRegex: true, colorHex: green),
            HighlightRule(name: "底色", pattern: "👩🏽‍🚀", colorHex: blue, style: .backgroundTint),
            HighlightRule(name: "下划线", pattern: "e\u{301}", colorHex: green, style: .underline),
            HighlightRule(name: "非法", pattern: "[", isRegex: true, colorHex: blue),
            HighlightRule(name: "关闭", pattern: "铜鱼符", colorHex: blue, isEnabled: false)
        ]
        let styler = ReaderParagraphStyler()
        let text = "  他说：“铜鱼符👩🏽‍🚀e\u{301}”。\r\n\n「再见」铜鱼"
        styler.update(text: text, config: config(rules: rules), accent: .primary)
        #expect(styler.paragraphs.map(\.id) == [0, 1])
        #expect(styler.paragraphs[0].rawText == "他说：“铜鱼符👩🏽‍🚀e\u{301}”。")
        let attr = styler.paragraphs[0].styledText
        #expect(String(attr.characters) == "　　他说：“铜鱼符👩🏽‍🚀e\u{301}”。")
        #expect(attr[try #require(attr.range(of: "他说"))].foregroundColor == nil)
        #expect(attr[try #require(attr.range(of: "“"))].foregroundColor == Color(uiColor: UIColor(hexString: "#884422")!))
        #expect(attr[try #require(attr.range(of: "铜鱼符"))].foregroundColor == Color(uiColor: UIColor(hexString: green)!))
        #expect(attr[try #require(attr.range(of: "👩🏽‍🚀"))].backgroundColor == Color(uiColor: UIColor(hexString: blue)!).opacity(0.20))
        #expect(attr[try #require(attr.range(of: "e\u{301}"))].underlineStyle == .single)
        #expect(attr[try #require(attr.range(of: "e\u{301}"))].underlineColor == UIColor(hexString: green))
        #expect(rules[0].matchRanges(in: "铜鱼符👩🏽‍🚀e\u{301}") == [NSRange(location: 0, length: 3), NSRange(location: 3, length: 7), NSRange(location: 10, length: 2)])
    }

    @Test func dropCapUsesFirstGraphemeAndKeepsLaterParagraphIndent() throws {
        let styler = ReaderParagraphStyler()
        styler.update(text: "👩🏽‍🚀e\u{301}铜鱼\n铜鱼", config: config(dropCap: true), accent: Color(uiColor: .systemPink))
        let first = styler.paragraphs[0].styledText
        let second = styler.paragraphs[1].styledText
        #expect(String(first.characters) == "👩🏽‍🚀e\u{301}铜鱼")
        #expect(String(second.characters) == "　　铜鱼")
        #expect(first[try #require(first.range(of: "👩🏽‍🚀"))].font != nil)
        #expect(first[try #require(first.range(of: "e\u{301}"))].font == nil)
        styler.update(text: "“引号不放大”", config: config(dropCap: true), accent: .primary)
        #expect(styler.paragraphs[0].styledText.runs.allSatisfy { $0.font == nil })
    }

    @Test func oneChapterBuildCompilesEachApplicableRuleOnceAndSkipsUnchangedInputs() {
        let styler = ReaderParagraphStyler()
        let cfg = config(rules: [HighlightRule(name: "literal", pattern: "铜鱼"), HighlightRule(name: "invalid", pattern: "[", isRegex: true)])
        let text = String(repeating: "他说：“铜鱼符。”\n", count: 100)
        styler.update(text: text, config: cfg, accent: .primary)
        #expect(styler.buildCount == 1)
        #expect(styler.ruleCompilationCount == 2)
        styler.update(text: text, config: cfg, accent: .primary)
        #expect(styler.buildCount == 1)
        #expect(styler.ruleCompilationCount == 2)
        styler.update(text: text + "尾声", config: cfg, accent: .primary)
        #expect(styler.buildCount == 2)
        #expect(styler.paragraphs.last?.rawText == "尾声")
    }

    @Test func ruleDarknessFontIndentAndAccentChangesInvalidateTheChapter() throws {
        let styler = ReaderParagraphStyler()
        let rule = HighlightRule(name: "tint", pattern: "铜鱼", style: .backgroundTint)
        styler.update(text: "铜鱼", config: config(rules: [rule]), accent: .primary)
        styler.update(text: "铜鱼", config: config(rules: [rule], dark: true), accent: .primary)
        let attr = styler.paragraphs[0].styledText
        #expect(attr[try #require(attr.range(of: "铜鱼"))].backgroundColor == Color(uiColor: UIColor(hexString: rule.colorHex)!).opacity(0.28))
        var changed = rule
        changed.pattern = "玉佩"
        styler.update(text: "铜鱼", config: config(rules: [changed], dark: true), accent: .primary)
        #expect(styler.paragraphs[0].styledText.runs.allSatisfy { $0.backgroundColor == nil })
        styler.update(text: "铜鱼", config: config(rules: [changed], dark: true, size: 28), accent: .primary)
        styler.update(text: "铜鱼", config: config(rules: [changed], dark: true, size: 28, indent: false), accent: .primary)
        styler.update(text: "铜鱼", config: config(rules: [changed], dark: true, size: 28, indent: false), accent: .secondary)
        #expect(styler.buildCount == 6)
        #expect(String(styler.paragraphs[0].styledText.characters) == "铜鱼")
    }

    @Test func productionSettingsFilterEnabledAndBookScopedRules() {
        let suite = "ReaderParagraphScope.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = HighlightRuleStore(defaults: defaults)
        let global = HighlightRule(name: "global", pattern: "铜鱼")
        let scoped = HighlightRule(name: "scoped", pattern: "玉佩", scope: "长安")
        rules.rules = [global, scoped, HighlightRule(name: "foreign", pattern: "铜鱼", scope: "别书"), HighlightRule(name: "disabled", pattern: "铜鱼", isEnabled: false)]
        let settings = ReaderSettingsStore(defaults: defaults, highlightRuleStore: rules)
        #expect(settings.typographyConfig(forBookTitle: "长安夜雨").highlightRules.map(\.id) == [global.id, scoped.id])
        #expect(settings.typographyConfig(forBookTitle: "陌上花").highlightRules.map(\.id) == [global.id])
    }

    @Test func canonicallyEquivalentUTF16ChangesStillReplaceTheSourceAndRule() {
        let styler = ReaderParagraphStyler()
        var rule = HighlightRule(name: "accent", pattern: "é")
        styler.update(text: "é", config: config(rules: [rule]), accent: .primary)
        styler.update(text: "e\u{301}", config: config(rules: [rule]), accent: .primary)
        #expect(styler.paragraphs[0].rawText.utf16.count == 2)
        rule.pattern = "e\u{301}"
        styler.update(text: "e\u{301}", config: config(rules: [rule]), accent: .primary)
        #expect(styler.buildCount == 3)
        #expect(styler.paragraphs[0].styledText.runs.contains { $0.foregroundColor == Color(uiColor: UIColor(hexString: rule.colorHex)!) })
    }

    private func config(rules: [HighlightRule] = [], dark: Bool = false, size: CGFloat = 19, indent: Bool = true, dropCap: Bool = false) -> ReaderTypographyConfig {
        var title = ChapterTitleThemeConfig.default
        title.dropCapEnabled = dropCap
        return ReaderTypographyConfig(fontFamily: .songti, fontSize: size, lineSpacing: 10, paragraphSpacing: 14, horizontalMargin: 22, verticalInsetTop: 52, verticalInsetBottom: 44, firstLineIndentEnabled: indent, theme: dark ? .dark : .paper, chapterTitleStyle: title, dialogueColorHex: "#884422", highlightRules: rules)
    }
}
