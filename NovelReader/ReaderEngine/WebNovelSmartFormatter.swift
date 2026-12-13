import Foundation
import Observation
import SwiftUI

/// Web-novel-specific smart typography & noise-cleanup engine:
/// - Strips / folds trailing author PS & monthly-ticket / recommendation begging notes
/// - Splits cramped adjacent dialogue quotes into separate paragraphs
/// - Normalizes half-width punctuation & stray spaces inside CJK prose
@Observable
@MainActor
final class WebNovelSmartFormatStore {
    static let shared = WebNovelSmartFormatStore()

    private enum Keys {
        static let enabled = "webNovelFormat.enabled.v1"
        static let stripAuthorPS = "webNovelFormat.stripAuthorPS.v1"
        static let splitDialogue = "webNovelFormat.splitDialogue.v1"
        static let normalizePunctuation = "webNovelFormat.normalizePunctuation.v1"
    }

    private let defaults: UserDefaults

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    var stripAuthorPS: Bool {
        didSet { defaults.set(stripAuthorPS, forKey: Keys.stripAuthorPS) }
    }
    var splitDialogue: Bool {
        didSet { defaults.set(splitDialogue, forKey: Keys.splitDialogue) }
    }
    var normalizePunctuation: Bool {
        didSet { defaults.set(normalizePunctuation, forKey: Keys.normalizePunctuation) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        self.stripAuthorPS = defaults.object(forKey: Keys.stripAuthorPS) as? Bool ?? true
        self.splitDialogue = defaults.object(forKey: Keys.splitDialogue) as? Bool ?? true
        self.normalizePunctuation = defaults.object(forKey: Keys.normalizePunctuation) as? Bool ?? true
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
            splitDialogue: defaults.object(forKey: Keys.splitDialogue) as? Bool ?? true,
            normalizePunctuation: defaults.object(forKey: Keys.normalizePunctuation) as? Bool ?? true
        )
    }
}

struct WebNovelSmartFormatConfig: Equatable, Sendable {
    let isEnabled: Bool
    let stripAuthorPS: Bool
    let splitDialogue: Bool
    let normalizePunctuation: Bool
}

enum WebNovelSmartFormatter {
    private nonisolated static let psPatterns: [NSRegularExpression] = [
        #"^\s*(?:PS|P\.S\.|ps|作者的话|作者有话说|本章完|求月票|求推荐票|求订阅|求收藏|求打赏)[：:：\s].*$"#,
        #"^\s*[（(【\[].*(?:求月票|求推荐|求订阅|求收藏|加更|本章完|未完待续|感谢.*打赏).*[）)】\]]\s*$"#,
        #"^\s*(?:感谢|多谢).{0,24}(?:月票|推荐票|打赏|盟主).*$"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private nonisolated static let crampedDialogueRegex = try? NSRegularExpression(
        pattern: #"(”|」)([\p{Han}A-Za-z0-9]{0,2})(“|「)"#
    )
    private nonisolated static let cjkCommaRegex = try? NSRegularExpression(pattern: #"([\p{Han}]),\s*([\p{Han}])"#)
    private nonisolated static let cjkQuestionRegex = try? NSRegularExpression(pattern: #"([\p{Han}])\?"#)
    private nonisolated static let cjkExclaimRegex = try? NSRegularExpression(pattern: #"([\p{Han}])!"#)
    private nonisolated static let multiSpaceRegex = try? NSRegularExpression(pattern: #"[ \t\u{3000}]{2,}"#)

    nonisolated static func applyIfEnabled(to text: String, config: WebNovelSmartFormatConfig = WebNovelSmartFormatStore.currentSnapshot()) -> String {
        guard config.isEnabled, !text.isEmpty else { return text }
        return format(text, config: config)
    }

    nonisolated static func format(_ text: String, config: WebNovelSmartFormatConfig) -> String {
        var lines = text.components(separatedBy: "\n")

        if config.stripAuthorPS {
            // Only remove trailing / standalone begging or PS lines while preserving core story prose.
            lines = lines.filter { rawLine in
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.count <= 90 else { return true }
                let ns = trimmed as NSString
                let range = NSRange(location: 0, length: ns.length)
                for regex in psPatterns {
                    if regex.firstMatch(in: trimmed, range: range) != nil {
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
            guard !line.isEmpty else { continue }

            if config.normalizePunctuation {
                line = applyRegex(cjkCommaRegex, to: line, template: "$1，$2")
                line = applyRegex(cjkQuestionRegex, to: line, template: "$1？")
                line = applyRegex(cjkExclaimRegex, to: line, template: "$1！")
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
    “你真的要去青云山?”少年皱眉说道,“那里可是禁地!”“怕什么,走吧。”
    PS：求月票求推荐票！感谢书友打赏，明天加更！
    """

    var body: some View {
        let previewConfig = WebNovelSmartFormatConfig(
            isEnabled: true,
            stripAuthorPS: store.stripAuthorPS,
            splitDialogue: store.splitDialogue,
            normalizePunctuation: store.normalizePunctuation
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

                    if store.isEnabled {
                        Divider().opacity(0.3)
                        Toggle(isOn: $store.stripAuthorPS) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("自动过滤章末求票与作者 PS")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Text("移除独立的求月票、求推荐票、打赏感谢与 PS 尾注行")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)

                        Toggle(isOn: $store.splitDialogue) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("粘连对话自动分段")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Text("将紧贴在一起的多人引号对话自动拆分为独立段落")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)

                        Toggle(isOn: $store.normalizePunctuation) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("中文标点与多余空格规整")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Text("把中文语境下的半角 , ? ! 自动修正为全角标点")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)
                    }
                }
                .padding(16)
                .groupedStudyCard(palette)

                VStack(alignment: .leading, spacing: 10) {
                    Text("实时排版效果预览")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)

                    Text(previewResult)
                        .font(.bookSerif(size: 15, weight: .regular))
                        .lineSpacing(6)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(16)
                .groupedStudyCard(palette)
            }
            .padding(18)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("网文智能排版净化")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }
}
