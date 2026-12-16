import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct AIGuideMarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            self.text = str
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// In-app viewer, one-tap copier, and Files exporter for the bundled `AI_THEME_PROMPT_GUIDE.md`.
struct ThemeAIGuideView: View {
    private enum DisplayTab: String, CaseIterable, Identifiable {
        case prompt = "开箱提示词"
        case fullGuide = "完整规范文档"
        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var selectedTab: DisplayTab = .prompt
    @State private var fullGuideText: String = ""
    @State private var quickPromptText: String = ""
    @State private var statusBanner: String?
    @State private var showFileExporter = false
    @State private var shareFileURL: URL?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var displayedSections: [String] {
        let source = (selectedTab == .prompt) ? quickPromptText : fullGuideText
        return source
            .components(separatedBy: "\n---\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text(statusBanner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            withAnimation(AppMotion.snappy) { self.statusBanner = nil }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.inkSecondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .studyCard(palette, cornerRadius: 16, showOrnament: false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                heroActionsCard

                Picker("阅读模式", selection: $selectedTab) {
                    ForEach(DisplayTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(displayedSections.enumerated()), id: \.offset) { _, section in
                        Text(section)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(palette.inkPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .studyCard(palette, cornerRadius: 16, showOrnament: false)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .animation(AppMotion.snappy, value: statusBanner)
        .groupedStudyCanvas(palette)
        .navigationTitle("AI 主题创作指南")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    exportAndShare()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("分享文档")
            }
        }
        .onAppear {
            if fullGuideText.isEmpty {
                fullGuideText = ThemeAIPromptHelper.loadBundledFullGuide()
            }
            if quickPromptText.isEmpty {
                quickPromptText = ThemeAIPromptHelper.buildGenerationPrompt()
            }
        }
        .fileExporter(
            isPresented: $showFileExporter,
            document: AIGuideMarkdownDocument(text: fullGuideText),
            contentType: .plainText,
            defaultFilename: "观页-AI主题创作指南.md"
        ) { result in
            switch result {
            case .success:
                statusBanner = "已保存「观页-AI主题创作指南.md」到文件"
            case .failure(let error):
                statusBanner = "保存失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { shareFileURL = nil } }
        )) {
            if let url = shareFileURL {
                ShareActivitySheet(activityItems: [url]) {
                    shareFileURL = nil
                }
            }
        }
    }

    private var heroActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ThemeSlotIconView(
                    slot: .themeAIGuide,
                    size: 18,
                    weight: .semibold,
                    customImageSize: 28
                )
                .foregroundStyle(palette.accent)
                .frame(width: 36, height: 36)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Schema v\(ThemePack.schemaVersion) · 全站 \(ThemeIconSlot.allCases.count) 槽位")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("透明贴纸 × CSS 骨架规范，支持直接复制或存为 .md 附件发给 AI")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }

            HStack(spacing: 10) {
                actionTile(
                    icon: "sparkles",
                    title: "复制提示词",
                    subtitle: "即发即用"
                ) {
                    UIPasteboard.general.string = quickPromptText
                    statusBanner = "已复制 AI 主题创作提示词"
                }

                actionTile(
                    icon: "doc.on.doc",
                    title: "复制全文",
                    subtitle: "\(max(1, fullGuideText.count / 1000))k 字"
                ) {
                    UIPasteboard.general.string = fullGuideText
                    statusBanner = "已复制完整 AI 主题创作指南（Markdown）"
                }

                actionTile(
                    icon: "folder.badge.plus",
                    title: "存到文件",
                    subtitle: "导出 .md"
                ) {
                    showFileExporter = true
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private func actionTile(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 68)
            .padding(.horizontal, 6)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.6)
            )
        }
        .buttonStyle(StudyCardPressStyle())
    }

    private func exportAndShare() {
        do {
            shareFileURL = try ThemeAIPromptHelper.exportGuideMarkdownFile()
        } catch {
            statusBanner = "生成导出文件失败：\(error.localizedDescription)"
        }
    }
}
