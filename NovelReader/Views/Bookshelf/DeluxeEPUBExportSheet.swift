import SwiftData
import SwiftUI
import UIKit

/// Deluxe EPUB packaging workshop: bundles cached chapters, ReplaceRule purification,
/// local/remote cached cover, typography stylesheet, volume grouping, and reader highlights appendix.
struct DeluxeEPUBExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    var onExported: (URL) -> Void

    @State private var typography: BookExportService.DeluxeEPUBTypographyPreset = .classicSong
    @State private var applyReplaceRules: Bool = true
    @State private var includeTitlePage: Bool = true
    @State private var includeNotesAppendix: Bool = true
    @State private var groupVolumesInTOC: Bool = true
    @State private var isPacking: Bool = false
    @State private var isConvertingToShelf: Bool = false
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var bookNotesCount: Int = 0
    @State private var cachedChaptersCount: Int = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    bookHeaderCard
                    optionsCard
                    if let successMessage {
                        Text(successMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4)
                    }
                    Button {
                        Task { await runPack(saveToBookshelf: false) }
                    } label: {
                        HStack(spacing: 8) {
                            if isPacking && !isConvertingToShelf {
                                ProgressView().tint(palette.primaryButtonFg)
                            } else {
                                Image(systemName: "shippingbox.fill")
                            }
                            Text(isPacking && !isConvertingToShelf ? "正在打包精装 EPUB…" : "生成并导出精装 EPUB")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isPacking)

                    Button {
                        Task { await runPack(saveToBookshelf: true) }
                    } label: {
                        HStack(spacing: 8) {
                            if isConvertingToShelf {
                                ProgressView().tint(palette.accent)
                            } else {
                                Image(systemName: "book.closed.fill")
                            }
                            Text(
                                isConvertingToShelf
                                    ? "正在生成净化版 EPUB 并加入书架…"
                                    : (book.sourceType == .localTXT ? "净化转存为本地 EPUB 加入书架" : "转存为精装本地 EPUB 加入书架")
                            )
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isPacking)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("精装 EPUB 打包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .task {
                let targetID = book.id
                let desc = FetchDescriptor<LocalReaderNote>(predicate: #Predicate { $0.bookID == targetID })
                bookNotesCount = (try? modelContext.fetchCount(desc)) ?? 0
                if book.sourceType == .localTXT || book.sourceType == .localEPUB {
                    cachedChaptersCount = book.chapters.count
                } else {
                    cachedChaptersCount = book.chapters.filter { ($0.cachedContent?.isEmpty == false) }.count
                }
            }
        }
    }

    private var bookHeaderCard: some View {
        HStack(spacing: 12) {
            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 6)
                .frame(width: 52, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.bookSerif(size: 16, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                Text(book.author.isEmpty ? "未知作者" : book.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Text("可打包 \(cachedChaptersCount) 章 · 含 \(bookNotesCount) 条本书批注")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("精装样式与内容选项")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            Picker("排版样式", selection: $typography) {
                ForEach(BookExportService.DeluxeEPUBTypographyPreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset)
                }
            }
            .pickerStyle(.segmented)

            Toggle("应用当前净化与替换规则", isOn: $applyReplaceRules).tint(palette.accent)
            Toggle("生成封面与书名扉页", isOn: $includeTitlePage).tint(palette.accent)
            Toggle("智能识别分卷嵌套目录", isOn: $groupVolumesInTOC).tint(palette.accent)
            Toggle("附带本书高亮与批注附录（\(bookNotesCount) 条）", isOn: $includeNotesAppendix)
                .tint(palette.accent)
                .disabled(bookNotesCount == 0)
        }
        .font(.subheadline)
        .foregroundStyle(palette.inkPrimary)
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    @MainActor
    private func runPack(saveToBookshelf: Bool) async {
        isPacking = true
        isConvertingToShelf = saveToBookshelf
        errorMessage = nil
        successMessage = nil
        defer {
            isPacking = false
            isConvertingToShelf = false
        }

        let chapters = await BookExportService.collectChapters(for: book)
        guard !chapters.isEmpty else {
            errorMessage = BookExportService.ExportError.noCachedChapters.localizedDescription
            return
        }

        let rules: [ReplaceRuleSnapshot]
        if applyReplaceRules {
            let ruleDesc = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
            rules = ((try? modelContext.fetch(ruleDesc)) ?? []).map(\.snapshot)
        } else {
            rules = []
        }

        let exportNotes: [BookExportService.ExportNote]
        if includeNotesAppendix && bookNotesCount > 0 {
            let targetID = book.id
            let noteDesc = FetchDescriptor<LocalReaderNote>(
                predicate: #Predicate { $0.bookID == targetID },
                sortBy: [SortDescriptor(\.createdAt, order: .forward)]
            )
            exportNotes = ((try? modelContext.fetch(noteDesc)) ?? []).map { n in
                BookExportService.ExportNote(
                    chapterTitle: n.chapterTitle.isEmpty ? "批注" : n.chapterTitle,
                    excerpt: n.paragraphExcerpt,
                    note: n.content,
                    createdAt: n.createdAt
                )
            }
        } else {
            exportNotes = []
        }

        var coverData: Data?
        if let relPath = book.coverLocalPath, !relPath.isEmpty {
            let coverURL = LocalFileStorage.booksRootDirectory
                .appendingPathComponent(book.id.uuidString, isDirectory: true)
                .appendingPathComponent(relPath)
            coverData = try? Data(contentsOf: coverURL)
        }
        if coverData == nil, let remote = book.coverRemoteURL, !remote.isEmpty,
           let img = await CoverImageCache.shared.loadImage(for: remote, referer: book.sourceIdentifier) {
            coverData = img.jpegData(compressionQuality: 0.85)
        }

        let options = BookExportService.DeluxeEPUBOptions(
            typography: typography,
            includeTitlePage: includeTitlePage,
            includeNotesAppendix: includeNotesAppendix,
            groupVolumesInTOC: groupVolumesInTOC,
            replaceRules: rules,
            notes: exportNotes
        )
        let title = book.title
        let author = book.author
        let intro = book.intro
        let finalCover = coverData

        do {
            let url = try await Task.detached(priority: .userInitiated) {
                try BookExportService.exportEPUB(
                    title: title,
                    author: author,
                    intro: intro,
                    chapters: chapters,
                    coverJPEGData: finalCover,
                    options: options
                )
            }.value
            if saveToBookshelf {
                defer { try? FileManager.default.removeItem(at: url) }
                let imported = try await Task.detached(priority: .userInitiated) {
                    try LocalEPUBProvider().importFile(from: url)
                }.value
                let epubBook = Book(
                    id: imported.bookID,
                    title: "\(title)（精装 EPUB）",
                    author: author.isEmpty ? imported.author : author,
                    intro: imported.intro,
                    sourceType: .localEPUB,
                    sourceIdentifier: imported.bookID.uuidString,
                    bookURL: url.lastPathComponent,
                    coverLocalPath: imported.coverLocalPath,
                    currentChapterIndex: min(max(0, book.currentChapterIndex), max(0, imported.chapters.count - 1)),
                    totalChapters: imported.chapters.count
                )
                epubBook.shelfGroup = book.shelfGroup
                modelContext.insert(epubBook)
                for meta in imported.chapters {
                    modelContext.insert(Chapter(
                        index: meta.index,
                        title: meta.title,
                        url: meta.url,
                        byteOffset: meta.byteOffset,
                        byteLength: meta.byteLength,
                        book: epubBook
                    ))
                }
                do {
                    try modelContext.save()
                } catch {
                    modelContext.delete(epubBook)
                    LocalFileStorage.deleteBookFiles(for: imported.bookID)
                    throw error
                }
                successMessage = "已生成净化版本地 EPUB《\(epubBook.title)》（共 \(imported.chapters.count) 章）并加入书架。"
            } else {
                dismiss()
                onExported(url)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
