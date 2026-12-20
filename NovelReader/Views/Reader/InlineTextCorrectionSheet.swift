import SwiftUI

/// WYSIWYG inline text correction sheet launched from Reader text selection.
/// Lets the user either hot-patch the selected phrase in the current chapter only,
/// or persist it as a book-scoped `ReplaceRule` with live match-count preview across cached chapters.
struct InlineTextCorrectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let originalText: String
    let previewStats: (currentChapterHits: Int, cachedChaptersAffected: Int, totalCachedHits: Int)
    let onApply: (_ original: String, _ replacement: String, _ scope: ReaderViewModel.InlineCorrectionScope) -> Int

    @State private var targetText: String
    @State private var replacementText: String
    @State private var scope: ReaderViewModel.InlineCorrectionScope = .bookReplaceRule

    init(
        originalText: String,
        previewStats: (currentChapterHits: Int, cachedChaptersAffected: Int, totalCachedHits: Int),
        onApply: @escaping (_ original: String, _ replacement: String, _ scope: ReaderViewModel.InlineCorrectionScope) -> Int
    ) {
        self.originalText = originalText
        self.previewStats = previewStats
        self.onApply = onApply
        _targetText = State(initialValue: originalText)
        _replacementText = State(initialValue: originalText)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("原文片段")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                            Spacer()
                            Text("本章命中 \(previewStats.currentChapterHits) 处 · 已缓存 \(previewStats.cachedChaptersAffected) 章共 \(previewStats.totalCachedHits) 处")
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                        }
                        TextField("需要修正的原文", text: $targetText, axis: .vertical)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1...4)
                            .padding(10)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("修正为（留空则直接删除此段）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                            Spacer()
                            Button("清空删除") {
                                replacementText = ""
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                        }
                        TextField("输入修正后的正确文字", text: $replacementText, axis: .vertical)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1...4)
                            .padding(10)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("生效范围")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)

                        Picker("生效范围", selection: $scope) {
                            Text("沉淀为本书替换规则").tag(ReaderViewModel.InlineCorrectionScope.bookReplaceRule)
                            Text("仅修正当前章缓存").tag(ReaderViewModel.InlineCorrectionScope.currentChapterOnly)
                        }
                        .pickerStyle(.segmented)

                        Text(scope == .bookReplaceRule
                             ? "自动写入本书净化替换规则（非正则纯文本），当前章、后续章节与精装 EPUB 导出均自动生效。"
                             : "仅修改当前章节本地正文缓存，不影响其他章节，适合单处笔误或吞字热修。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    Button {
                        _ = onApply(targetText, replacementText, scope)
                        dismiss()
                    } label: {
                        Text(replacementText.isEmpty ? "确认删除并刷新正文" : "应用修正并刷新正文")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || targetText == replacementText)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("正文所见即所得纠错")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
