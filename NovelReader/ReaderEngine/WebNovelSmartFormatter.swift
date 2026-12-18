import Foundation
import Observation
import SwiftUI

/// Web-novel-specific smart typography & noise-cleanup engine (wired directly into `ChapterBodyText`
/// before CoreText pagination & vertical rendering):
/// - Strips trailing author PS & monthly-ticket / recommendation begging notes
/// - Strips anti-piracy site watermarks, next-page ads, and domain promo lines
/// - Decodes stray HTML entities & strips zero-width / weird indent characters
/// - Splits cramped adjacent dialogue quotes into separate paragraphs
/// - Normalizes half-width CJK punctuation, straight quotes, ellipses (`...` -> `……`), and dashes (`--` -> `——`)
@Observable
@MainActor
final class WebNovelSmartFormatStore {
    static let shared = WebNovelSmartFormatStore()
    static let didChangeNotification = Notification.Name("NovelReader.WebNovelSmartFormatDidChange")

    private enum Keys {
        static let enabled = "webNovelFormat.enabled.v1"
        static let stripAuthorPS = "webNovelFormat.stripAuthorPS.v1"
        static let stripSiteWatermarks = "webNovelFormat.stripSiteWatermarks.v1"
        static let cleanEntitiesAndInvisible = "webNovelFormat.cleanEntitiesAndInvisible.v1"
        static let splitDialogue = "webNovelFormat.splitDialogue.v1"
        static let normalizePunctuation = "webNovelFormat.normalizePunctuation.v1"
        static let normalizeQuotesAndDashes = "webNovelFormat.normalizeQuotesAndDashes.v1"
    }

    private let defaults: UserDefaults

    var isEnabled: Bool {
        didSet { persist(isEnabled, key: Keys.enabled) }
    }
    var stripAuthorPS: Bool {
        didSet { persist(stripAuthorPS, key: Keys.stripAuthorPS) }
    }
    var stripSiteWatermarks: Bool {
        didSet { persist(stripSiteWatermarks, key: Keys.stripSiteWatermarks) }
    }
    var cleanEntitiesAndInvisible: Bool {
        didSet { persist(cleanEntitiesAndInvisible, key: Keys.cleanEntitiesAndInvisible) }
    }
    var splitDialogue: Bool {
        didSet { persist(splitDialogue, key: Keys.splitDialogue) }
    }
    var normalizePunctuation: Bool {
        didSet { persist(normalizePunctuation, key: Keys.normalizePunctuation) }
    }
    var normalizeQuotesAndDashes: Bool {
        didSet { persist(normalizeQuotesAndDashes, key: Keys.normalizeQuotesAndDashes) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        self.stripAuthorPS = defaults.object(forKey: Keys.stripAuthorPS) as? Bool ?? true
        self.stripSiteWatermarks = defaults.object(forKey: Keys.stripSiteWatermarks) as? Bool ?? true
        self.cleanEntitiesAndInvisible = defaults.object(forKey: Keys.cleanEntitiesAndInvisible) as? Bool ?? true
        self.splitDialogue = defaults.object(forKey: Keys.splitDialogue) as? Bool ?? true
        self.normalizePunctuation = defaults.object(forKey: Keys.normalizePunctuation) as? Bool ?? true
        self.normalizeQuotesAndDashes = defaults.object(forKey: Keys.normalizeQuotesAndDashes) as? Bool ?? true
    }

    private func persist(_ value: Bool, key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    var statusBadgeText: String {
        isEnabled ? "已开启" : "未开启"
    }

    /// Thread-safe snapshot read directly from UserDefaults for nonisolated chapter preparation.
    nonisolated static func currentSnapshot(defaults: UserDefaults = .standard) -> WebNovelSmartFormatConfig {
        let enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        return WebNovelSmartFormatConfig(
            isEnabled: enabled,
            stripAuthorPS: defaults.object(forKey: Keys.stripAuthorPS) as? Bool ?? true,
            stripSiteWatermarks: defaults.object(forKey: Keys.stripSiteWatermarks) as? Bool ?? true,
            cleanEntitiesAndInvisible: defaults.object(forKey: Keys.cleanEntitiesAndInvisible) as? Bool ?? true,
            splitDialogue: defaults.object(forKey: Keys.splitDialogue) as? Bool ?? true,
            normalizePunctuation: defaults.object(forKey: Keys.normalizePunctuation) as? Bool ?? true,
            normalizeQuotesAndDashes: defaults.object(forKey: Keys.normalizeQuotesAndDashes) as? Bool ?? true
        )
    }
}

struct WebNovelSmartFormatConfig: Equatable, Sendable {
    let isEnabled: Bool
    let stripAuthorPS: Bool
    let stripSiteWatermarks: Bool
    let cleanEntitiesAndInvisible: Bool
    let splitDialogue: Bool
    let normalizePunctuation: Bool
    let normalizeQuotesAndDashes: Bool

    init(
        isEnabled: Bool,
        stripAuthorPS: Bool = true,
        stripSiteWatermarks: Bool = true,
        cleanEntitiesAndInvisible: Bool = true,
        splitDialogue: Bool = true,
        normalizePunctuation: Bool = true,
        normalizeQuotesAndDashes: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.stripAuthorPS = stripAuthorPS
        self.stripSiteWatermarks = stripSiteWatermarks
        self.cleanEntitiesAndInvisible = cleanEntitiesAndInvisible
        self.splitDialogue = splitDialogue
        self.normalizePunctuation = normalizePunctuation
        self.normalizeQuotesAndDashes = normalizeQuotesAndDashes
    }
}

enum WebNovelSmartFormatter {
    private nonisolated static let psPatterns: [NSRegularExpression] = [
        #"^\s*(?:PS|P\.S\.|ps|作者的话|作者有话说|本章完|求月票|求推荐票|求订阅|求收藏|求打赏)[：:：\s].*$"#,
        #"^\s*[（(【\[].*(?:求月票|求推荐|求订阅|求收藏|加更|本章完|未完待续|感谢.*打赏).*[）)】\]]\s*$"#,
        #"^\s*(?:感谢|多谢).{0,24}(?:月票|推荐票|打赏|盟主).*$"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private nonisolated static let watermarkPatterns: [NSRegularExpression] = [
        #"^\s*.*(?:本章未完|请点击下一页|点击下一页继续阅读|小主，这个章节后面还有哦|请翻页继续阅读).*$"#,
        #"^\s*.*(?:请记住本书首发域名|手机用户请浏览|最新章节请访问|无弹窗小说|笔趣阁|首发域名|高速全文字手打|记住本站网址).*$"#,
        #"^\s*[（(【\[]?\s*(?:未完待续|本章完|全文完|下章继续)\s*[）)】\]]?\s*$"#,
        #"^\s*.*(?:https?://|www\.)[A-Za-z0-9\-]+\.[A-Za-z]{2,}.*$"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private nonisolated static let invisibleCharsRegex = try? NSRegularExpression(
        pattern: #"[\u{200B}\u{200C}\u{200D}\u{2060}\u{FEFF}\u{00AD}]"#
    )
    private nonisolated static let leadingIndentRegex = try? NSRegularExpression(
        pattern: #"^[\s\u{3000}\u{00A0}]+"#
    )
    private nonisolated static let crampedDialogueRegex = try? NSRegularExpression(
        pattern: #"(”|」)([\p{Han}A-Za-z0-9]{0,2})(“|「)"#
    )
    private nonisolated static let cjkCommaRegex = try? NSRegularExpression(pattern: #"([\p{Han}]),\s*([\p{Han}])"#)
    private nonisolated static let cjkQuestionRegex = try? NSRegularExpression(pattern: #"([\p{Han}])\?"#)
    private nonisolated static let cjkExclaimRegex = try? NSRegularExpression(pattern: #"([\p{Han}])!"#)
    private nonisolated static let cjkColonRegex = try? NSRegularExpression(pattern: #"([\p{Han}]):(\s*["“「\p{Han}])"#)
    private nonisolated static let cjkSemicolonRegex = try? NSRegularExpression(pattern: #"([\p{Han}]);(\s*[\p{Han}])"#)
    private nonisolated static let multiSpaceRegex = try? NSRegularExpression(pattern: #"[ \t\u{3000}\u{00A0}]{2,}"#)
    private nonisolated static let asciiEllipsisRegex = try? NSRegularExpression(pattern: #"\.{3,}|。{3,}"#)
    private nonisolated static let asciiDashRegex = try? NSRegularExpression(pattern: #"([\p{Han}”」])-{2,}([\p{Han}“「])"#)
    private nonisolated static let pairedStraightQuoteRegex = try? NSRegularExpression(pattern: #""([^"\n]{1,240})""#)

    nonisolated static func applyIfEnabled(
        to text: String,
        config: WebNovelSmartFormatConfig = WebNovelSmartFormatStore.currentSnapshot()
    ) -> String {
        guard config.isEnabled, !text.isEmpty else { return text }
        return format(text, config: config)
    }

    nonisolated static func format(_ text: String, config: WebNovelSmartFormatConfig) -> String {
        var normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if config.cleanEntitiesAndInvisible {
            normalized = decodeCommonEntities(normalized)
            normalized = applyRegex(invisibleCharsRegex, to: normalized, template: "")
        }

        var lines = normalized.components(separatedBy: "\n")

        if config.stripAuthorPS || config.stripSiteWatermarks {
            lines = lines.filter { rawLine in
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return true }
                // Guard against accidentally deleting long story paragraphs.
                guard trimmed.count <= 110 else { return true }
                let ns = trimmed as NSString
                let range = NSRange(location: 0, length: ns.length)
                if config.stripAuthorPS {
                    for regex in psPatterns where regex.firstMatch(in: trimmed, range: range) != nil {
                        return false
                    }
                }
                if config.stripSiteWatermarks {
                    for regex in watermarkPatterns where regex.firstMatch(in: trimmed, range: range) != nil {
                        return false
                    }
                }
                return true
            }
        }

        var output: [String] = []
        output.reserveCapacity(lines.count)

        for rawLine in lines {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if config.cleanEntitiesAndInvisible {
                line = applyRegex(leadingIndentRegex, to: line, template: "")
            }
            guard !line.isEmpty else { continue }

            if config.normalizeQuotesAndDashes {
                line = applyRegex(pairedStraightQuoteRegex, to: line, template: "“$1”")
                line = applyRegex(asciiEllipsisRegex, to: line, template: "……")
                line = applyRegex(asciiDashRegex, to: line, template: "$1——$2")
            }

            if config.normalizePunctuation {
                line = applyRegex(cjkCommaRegex, to: line, template: "$1，$2")
                line = applyRegex(cjkQuestionRegex, to: line, template: "$1？")
                line = applyRegex(cjkExclaimRegex, to: line, template: "$1！")
                line = applyRegex(cjkColonRegex, to: line, template: "$1：$2")
                line = applyRegex(cjkSemicolonRegex, to: line, template: "$1；$2")
                line = applyRegex(multiSpaceRegex, to: line, template: " ")
            }

            if config.splitDialogue, let regex = crampedDialogueRegex {
                let ns = line as NSString
                let replaced = regex.stringByReplacingMatches(
                    in: line,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "$1\n$2$3"
                )
                for part in replaced.components(separatedBy: "\n") {
                    let p = part.trimmingCharacters(in: .whitespaces)
                    if !p.isEmpty { output.append(p) }
                }
            } else {
                output.append(line)
            }
        }

        return output.joined(separator: "\n")
    }

    private nonisolated static func decodeCommonEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&emsp;", with: " ")
            .replacingOccurrences(of: "&ensp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private nonisolated static func applyRegex(_ regex: NSRegularExpression?, to text: String, template: String) -> String {
        guard let regex else { return text }
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }
}

/// Settings page for Web-Novel Smart Typography & Cleanup with a live before/after preview.
struct WebNovelSmartFormatSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = WebNovelSmartFormatStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private static let sampleRaw = """
    &nbsp;&nbsp;"你真的要去青云山?"少年皱眉说道:"那里可是禁地...""怕什么,走吧--天塌下来我顶着!"
    本章未完，请点击下一页继续阅读，请记住本书首发域名 www.example.com
    PS：求月票求推荐票！感谢书友打赏，明天加更！
    """

    var body: some View {
        let previewConfig = WebNovelSmartFormatConfig(
            isEnabled: true,
            stripAuthorPS: store.stripAuthorPS,
            stripSiteWatermarks: store.stripSiteWatermarks,
            cleanEntitiesAndInvisible: store.cleanEntitiesAndInvisible,
            splitDialogue: store.splitDialogue,
            normalizePunctuation: store.normalizePunctuation,
            normalizeQuotesAndDashes: store.normalizeQuotesAndDashes
        )
        let previewResult = store.isEnabled
            ? WebNovelSmartFormatter.format(Self.sampleRaw, config: previewConfig)
            : Self.sampleRaw

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("启用网文专属智能排版净化", isOn: $store.isEnabled)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .tint(palette.accent)

                    Text("已接入阅读器正文渲染管线，开启后对在线书源与本地 TXT/EPUB 章节实时生效。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)

                    if store.isEnabled {
                        Divider().opacity(0.3)
                        ruleToggle(
                            title: "自动过滤章末求票与作者 PS",
                            subtitle: "移除独立的求月票、求推荐票、打赏感谢与 PS 尾注行",
                            isOn: $store.stripAuthorPS
                        )
                        ruleToggle(
                            title: "过滤防盗水印与站点引流句",
                            subtitle: "移除「点击下一页继续阅读」、首发域名与网址推广行",
                            isOn: $store.stripSiteWatermarks
                        )
                        ruleToggle(
                            title: "清理 HTML 实体与乱码缩进",
                            subtitle: "自动解码 &nbsp; 等残留实体、去除零宽隐形符与杂乱段首空格",
                            isOn: $store.cleanEntitiesAndInvisible
                        )
                        ruleToggle(
                            title: "粘连对话自动分段",
                            subtitle: "将紧贴在一起的多人引号对话自动拆分为独立段落",
                            isOn: $store.splitDialogue
                        )
                        ruleToggle(
                            title: "中文标点与多余空格规整",
                            subtitle: "把中文语境下的半角 , ? ! : ; 自动修正为全角标点",
                            isOn: $store.normalizePunctuation
                        )
                        ruleToggle(
                            title: "弯引号、省略号与破折号规整",
                            subtitle: "自动将直引号 \"\"、...、-- 规整为 “”、……、——",
                            isOn: $store.normalizeQuotesAndDashes
                        )
                    }
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 20, showOrnament: false)

                VStack(alignment: .leading, spacing: 8) {
                    Text("实时排版效果预览")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)

                    Text(previewResult)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 20, showOrnament: false)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("网文智能排版净化")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ruleToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .tint(palette.accent)
    }
}
