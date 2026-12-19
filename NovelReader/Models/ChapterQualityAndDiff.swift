import SwiftData
import SwiftUI

// MARK: - 1-Tap Purification Rule Packs (Feature 8)

struct ReplaceRulePack: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let systemImage: String
    let rules: [(name: String, pattern: String, replacement: String, isRegex: Bool)]

    static let curatedPacks: [ReplaceRulePack] = [
        ReplaceRulePack(
            id: "anti_ad",
            title: "防盗与广告净化套装",
            subtitle: "清除求月票、网址水印、本章未完提示",
            systemImage: "shield.lefthalf.filled",
            rules: [
                ("清除网址水印", #"(?i)(?:https?://|www\.)[a-z0-9._/-]+"#, "", true),
                ("清除求票/催更尾注", #"[（(【\[][^）)】\]]*(?:求月票|求推荐|求收藏|求订阅|本章完|未完待续|请收藏本站)[^）)】\]]*[）)】\]]"#, "", true),
                ("清除盗版站提示行", #"(?m)^.*(?:笔趣阁|顶点小说|最快更新|最新章节请访问|手机用户请浏览|无弹窗).*$\n?"#, "", true)
            ]
        ),
        ReplaceRulePack(
            id: "whitespace_polish",
            title: "排版与空行修复套装",
            subtitle: "合并多余空行、清除不可见零宽字符",
            systemImage: "text.alignleft",
            rules: [
                ("清除零宽防盗字符", #"[\u{200B}-\u{200D}\u{FEFF}]"#, "", true),
                ("合并连续空行", #"\n{3,}"#, "\n\n", true),
                ("修正常见 HTML 实体", #"&nbsp;|&#160;"#, " ", true)
            ]
        ),
        ReplaceRulePack(
            id: "punctuation_fix",
            title: "符号与省略号规范",
            subtitle: "统一残缺省略号与连续错乱标点",
            systemImage: "quote.opening",
            rules: [
                ("规范省略号", #"\.{3,}"#, "……", true),
                ("清理多余连续感叹号", #"！{4,}"#, "！！！", true)
            ]
        )
    ]

    @MainActor
    func install(into modelContext: ModelContext, existingRules: [ReplaceRule]) -> Int {
        var added = 0
        for item in rules {
            if !existingRules.contains(where: { $0.pattern == item.pattern }) {
                modelContext.insert(
                    ReplaceRule(
                        name: item.name,
                        pattern: item.pattern,
                        replacement: item.replacement,
                        isRegex: item.isRegex,
                        isEnabled: true
                    )
                )
                added += 1
            }
        }
        if added > 0 {
            try? modelContext.save()
        }
        return added
    }
}

// MARK: - Chapter Quality Inspector (Feature 8)

struct ChapterQualityIssue: Equatable, Sendable {
    let summary: String
    let detail: String
    let severity: Severity

    enum Severity: Sendable {
        case warning
        case critical
    }
}

enum ChapterQualityInspector {
    /// Lightweight offline heuristic detecting garbled encoding, abnormally short chapters,
    /// anti-piracy placeholder notices, or duplicate paragraphs.
    static func inspect(chapterText: String) -> ChapterQualityIssue? {
        let trimmed = chapterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Replacement char / garbled mojibake check
        let replacementCount = trimmed.filter { $0 == "\u{FFFD}" }.count
        if replacementCount >= 4 {
            return ChapterQualityIssue(
                summary: "检测到乱码或缺失字符",
                detail: "本章包含 \(replacementCount) 处无法解码字符，建议一键换源。",
                severity: .critical
            )
        }

        // 2. Anti-piracy / incomplete notice
        let antiPiracyMarkers = ["正在手打中", "请稍等片刻", "内容更新后，请重新刷新", "本章为防盗章", "防盗章节"]
        if let hit = antiPiracyMarkers.first(where: { trimmed.contains($0) }) {
            return ChapterQualityIssue(
                summary: "疑似防盗章或未同步正文",
                detail: "正文包含「\(hit)」，建议切换其他书源或稍后刷新。",
                severity: .critical
            )
        }

        // 3. Abnormally short chapter
        if trimmed.count < 160 {
            return ChapterQualityIssue(
                summary: "本章字数异常偏短（\(trimmed.count) 字）",
                detail: "可能是目录抓取残缺或VIP截断，建议一键换源校验。",
                severity: .warning
            )
        }

        // 4. Duplicate paragraph check
        let paragraphs = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 24 }
        if paragraphs.count >= 6 {
            let uniqueCount = Set(paragraphs).count
            let dupRatio = 1.0 - Double(uniqueCount) / Double(paragraphs.count)
            if dupRatio >= 0.30 {
                return ChapterQualityIssue(
                    summary: "检测到大量重复段落",
                    detail: "重复率约 \(Int(dupRatio * 100))%，可能是书源抓取异常，建议换源。",
                    severity: .warning
                )
            }
        }
        return nil
    }
}

// MARK: - Multi-Source / Multi-Version Chapter Diff Comparator (Feature 9)

struct ChapterDiffLine: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case unchanged
        case added
        case removed
    }

    let id: Int
    let kind: Kind
    let text: String
}

enum ChapterDiffComparator {
    /// Computes paragraph-level LCS diff between `currentText` (A) and `candidateText` (B).
    static func diffParagraphs(current: String, candidate: String) -> [ChapterDiffLine] {
        let a = splitParagraphs(current)
        let b = splitParagraphs(candidate)
        let n = a.count
        let m = b.count
        guard n + m <= 400 else {
            // Fast linear fallback for huge chapters
            var fallback: [ChapterDiffLine] = []
            let maxCount = max(n, m)
            var idx = 0
            for i in 0..<maxCount {
                let la = i < n ? a[i] : nil
                let lb = i < m ? b[i] : nil
                if la == lb, let la {
                    fallback.append(ChapterDiffLine(id: idx, kind: .unchanged, text: la)); idx += 1
                } else {
                    if let la { fallback.append(ChapterDiffLine(id: idx, kind: .removed, text: la)); idx += 1 }
                    if let lb { fallback.append(ChapterDiffLine(id: idx, kind: .added, text: lb)); idx += 1 }
                }
            }
            return fallback
        }

        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }

        var result: [ChapterDiffLine] = []
        var i = 0, j = 0, id = 0
        while i < n && j < m {
            if a[i] == b[j] {
                result.append(ChapterDiffLine(id: id, kind: .unchanged, text: a[i]))
                i += 1; j += 1; id += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                result.append(ChapterDiffLine(id: id, kind: .removed, text: a[i]))
                i += 1; id += 1
            } else {
                result.append(ChapterDiffLine(id: id, kind: .added, text: b[j]))
                j += 1; id += 1
            }
        }
        while i < n {
            result.append(ChapterDiffLine(id: id, kind: .removed, text: a[i]))
            i += 1; id += 1
        }
        while j < m {
            result.append(ChapterDiffLine(id: id, kind: .added, text: b[j]))
            j += 1; id += 1
        }
        return result
    }

    private static func splitParagraphs(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Side-by-side / inline chapter diff comparison sheet with 1-tap adopt-to-cache.
struct ChapterDiffSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let chapterTitle: String
    let currentText: String
    let onAdoptCandidate: (String) -> Void

    @State private var candidateText = ""
    @State private var showOnlyChanges = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var diffLines: [ChapterDiffLine] {
        guard !candidateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let all = ChapterDiffComparator.diffParagraphs(current: currentText, candidate: candidateText)
        return showOnlyChanges ? all.filter { $0.kind != .unchanged } : all
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("粘贴另一书源 / 精校版正文进行 Diff 比对")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Button("从剪贴板粘贴") {
                                if let pasted = UIPasteboard.general.string {
                                    candidateText = pasted
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                        }

                        TextEditor(text: $candidateText)
                            .font(.caption)
                            .frame(minHeight: 100, maxHeight: 160)
                            .padding(8)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    if !diffLines.isEmpty {
                        let addedCount = diffLines.filter { $0.kind == .added }.count
                        let removedCount = diffLines.filter { $0.kind == .removed }.count
                        HStack {
                            Text("差异：+\(addedCount) 新增 · -\(removedCount) 缺失")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Toggle("仅看差异", isOn: $showOnlyChanges)
                                .labelsHidden()
                                .tint(palette.accent)
                            Text("仅看差异")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(diffLines) { line in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(line.kind == .added ? "+" : (line.kind == .removed ? "−" : " "))
                                        .font(.caption.monospaced().weight(.bold))
                                        .foregroundStyle(
                                            line.kind == .added ? Color.green :
                                            (line.kind == .removed ? Color.red : palette.inkMuted)
                                        )
                                        .frame(width: 12)
                                    Text(line.text)
                                        .font(.bookSerif(size: 13.5))
                                        .foregroundStyle(palette.inkPrimary)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    line.kind == .added ? Color.green.opacity(0.12) :
                                    (line.kind == .removed ? Color.red.opacity(0.12) : Color.clear),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            }
                        }
                        .padding(10)
                        .studyCard(palette, cornerRadius: 16)

                        Button {
                            onAdoptCandidate(candidateText)
                            dismiss()
                        } label: {
                            Label("采用对比版本覆盖本章缓存", systemImage: "checkmark.seal.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("章节 Diff 校验 · \(chapterTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
        }
    }
}
