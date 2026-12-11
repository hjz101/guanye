import SwiftData
import SwiftUI
import UIKit

/// Clean Liquid Glass sheet for clipping web articles into the bookshelf ("稍后阅读")
/// with clipboard URL extraction and live Readability preview.
struct WebArticleImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    var initialURL: String = ""
    var onOpenImportedBook: ((Book) -> Void)? = nil

    @State private var urlInput: String = ""
    @State private var selectedGroup: String = "稍后阅读"
    @State private var isFetching = false
    @State private var errorMessage: String?
    @State private var extracted: ExtractedWebArticle?
    @State private var didAutoPasteInitial = false

    private let presetGroups = ["稍后阅读", "精选长文", "技术专栏", "行业观察"]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    AnyView(inputSection)

                    if isFetching {
                        HStack(spacing: 10) {
                            ProgressView().tint(palette.accent)
                            Text("正在提取网页正文并清洗广告元素…")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .studyCard(palette, cornerRadius: 16)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(palette.accent)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 16)
                    }

                    if let article = extracted {
                        AnyView(previewCard(article))
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("收录网页长文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if !didAutoPasteInitial {
                    didAutoPasteInitial = true
                    if !initialURL.isEmpty {
                        urlInput = initialURL
                        Task { await fetchPreview() }
                    } else if UIPasteboard.general.hasURLs,
                              let clipURL = UIPasteboard.general.url?.absoluteString,
                              !clipURL.isEmpty {
                        urlInput = clipURL
                    }
                }
            }
        }
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("粘贴文章链接或包含网址的分享文案，自动提取正文存入书架，享受纸感排版、划线、AI 伴读与听书。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 8) {
                TextField("https://...", text: $urlInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textFieldStyle(.plain)
                    .padding(11)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(palette.inkPrimary)

                Button {
                    if let raw = UIPasteboard.general.string,
                       let found = WebArticleImporter.extractFirstHTTPURL(from: raw) {
                        urlInput = found
                    } else if let u = UIPasteboard.general.url?.absoluteString {
                        urlInput = u
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 44)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("从剪贴板识别链接")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presetGroups, id: \.self) { group in
                        let selected = selectedGroup == group
                        Button {
                            selectedGroup = group
                        } label: {
                            Text(group)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(selected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                Task { await fetchPreview() }
            } label: {
                Label("解析网页正文", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .disabled(isFetching || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func previewCard(_ article: ExtractedWebArticle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(article.title)
                .font(.bookSerif(size: 18, weight: .bold))
                .foregroundStyle(palette.inkPrimary)

            HStack(spacing: 8) {
                Label(article.author, systemImage: "person.text.rectangle")
                Text("·")
                Text("约 \(article.wordCount) 字")
            }
            .font(.caption)
            .foregroundStyle(palette.inkMuted)

            Divider().opacity(0.35)

            Text(article.excerpt)
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(5)
                .lineLimit(5)

            HStack(spacing: 10) {
                Button {
                    saveArticle(article, openImmediately: false)
                } label: {
                    Label("收进「\(selectedGroup)」", systemImage: "tray.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)

                Button {
                    saveArticle(article, openImmediately: true)
                } label: {
                    Label("收录并阅读", systemImage: "book.pages.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func fetchPreview() async {
        errorMessage = nil
        extracted = nil
        isFetching = true
        defer { isFetching = false }

        do {
            extracted = try await WebArticleImporter.fetchAndExtract(urlString: urlInput)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveArticle(_ article: ExtractedWebArticle, openImmediately: Bool) {
        do {
            let book = try WebArticleImporter.saveToBookshelf(
                article,
                shelfGroup: selectedGroup,
                modelContext: modelContext
            )
            dismiss()
            if openImmediately {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    onOpenImportedBook?(book)
                }
            }
        } catch {
            errorMessage = "保存到书架失败：\(error.localizedDescription)"
        }
    }
}
