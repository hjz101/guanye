import SwiftData
import SwiftUI
import UIKit

/// Landscape / iPad Markdown study notes editor panel bound to the current book & chapter.
struct SplitStudyNoteEditorPane: View {
    let bookID: UUID
    let bookTitle: String
    let chapterIndex: Int
    let chapterTitle: String
    var currentExcerpt: String = ""
    let palette: AppSkinPalette

    @State private var draftText: String = ""
    @State private var isPreviewMode = false
    @State private var copiedFeedback = false

    private let store = ChapterStudyNotesStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("模式", selection: $isPreviewMode) {
                    Text("编辑").tag(false)
                    Text("预览").tag(true)
                }
                .pickerStyle(.segmented)

                Button {
                    let exported = store.exportAllMarkdown(for: bookID, bookTitle: bookTitle)
                    if !exported.isEmpty {
                        UIPasteboard.general.string = exported
                        copiedFeedback = true
                    }
                } label: {
                    Label(copiedFeedback ? "已复制" : "导出", systemImage: copiedFeedback ? "checkmark" : "square.and.arrow.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !isPreviewMode {
                HStack(spacing: 6) {
                    quickInsertChip("## 标题", insert: "\n## ")
                    quickInsertChip(
                        currentExcerpt.isEmpty ? "> 摘录" : "> 引用本页",
                        insert: currentExcerpt.isEmpty ? "\n> " : "\n> \(currentExcerpt.replacingOccurrences(of: "\n", with: " "))\n"
                    )
                    quickInsertChip("- 要点", insert: "\n- ")
                    Spacer()
                }

                TextEditor(text: $draftText)
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(palette.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 260)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onChange(of: draftText) { _, newValue in
                        store.saveMarkdown(newValue, for: bookID, chapterIndex: chapterIndex, chapterTitle: chapterTitle)
                    }
            } else {
                let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    Text("本章暂无研读笔记，切换到「编辑」即可用 Markdown 记录思路。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
                } else {
                    Text(LocalizedStringKey(trimmed))
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 12)
                }
            }
        }
        .onAppear {
            draftText = store.markdown(for: bookID, chapterIndex: chapterIndex)
            copiedFeedback = false
        }
        .onChange(of: chapterIndex) { _, newIndex in
            draftText = store.markdown(for: bookID, chapterIndex: newIndex)
            copiedFeedback = false
        }
        .onReceive(NotificationCenter.default.publisher(for: ChapterStudyNotesStore.didAppendExcerptNotification)) { note in
            guard let targetBook = note.userInfo?["bookID"] as? UUID,
                  targetBook == bookID,
                  let targetChapter = note.userInfo?["chapterIndex"] as? Int,
                  targetChapter == chapterIndex else { return }
            draftText = store.markdown(for: bookID, chapterIndex: chapterIndex)
        }
    }

    private func quickInsertChip(_ label: String, insert: String) -> some View {
        Button {
            draftText += insert
        } label: {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Side-by-side second book reader inside the split companion sidebar (e.g. original vs translation / commentary).
struct SplitSecondBookReaderView: View {
    let primaryBookID: UUID
    var primaryChapterIndex: Int = 0
    let palette: AppSkinPalette

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var shelfBooks: [Book]

    @State private var selectedBookID: UUID? = nil
    @State private var chapterIndex: Int = 0
    @State private var didSeedInitialChapter = false
    @State private var syncChapterWithPrimary = false
    @State private var chapterText: String = ""
    @State private var isLoading = false

    private var candidateBooks: [Book] {
        shelfBooks.filter { $0.id != primaryBookID && $0.isInBookshelf && !$0.isAudioBook && !$0.isMangaBook && !$0.isVideoBook && $0.sourceType != .localPDF }
    }

    private var activeBook: Book? {
        if let id = selectedBookID, let match = candidateBooks.first(where: { $0.id == id }) {
            return match
        }
        return candidateBooks.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if candidateBooks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("书架暂无其他可对照的文本书籍")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else if let secondBook = activeBook {
                let sortedChapters = secondBook.sortedChapters
                Menu {
                    ForEach(candidateBooks) { candidate in
                        Button(candidate.title) {
                            selectedBookID = candidate.id
                            chapterIndex = min(max(0, candidate.currentChapterIndex), max(0, candidate.sortedChapters.count - 1))
                        }
                    }
                } label: {
                    HStack {
                        Image(systemName: "book.closed.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text(secondBook.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 40)
                    .studyCard(palette, cornerRadius: 12)
                }

                if sortedChapters.indices.contains(chapterIndex) {
                    Toggle("锁定同步主书章节号", isOn: $syncChapterWithPrimary)
                        .font(.caption2.weight(.medium))
                        .tint(palette.accent)
                        .padding(.horizontal, 2)

                    HStack(spacing: 8) {
                        Button {
                            if chapterIndex > 0 { chapterIndex -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .background(palette.cardElevated, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(chapterIndex <= 0)

                        Text(sortedChapters[chapterIndex].title)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)

                        Button {
                            if chapterIndex + 1 < sortedChapters.count { chapterIndex += 1 }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .background(palette.cardElevated, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(chapterIndex + 1 >= sortedChapters.count)
                    }
                }

                if isLoading {
                    ProgressView("载入对照章节…")
                        .tint(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else if chapterText.isEmpty {
                    Text("该章节尚未缓存本地正文，请先打开该书或缓存后再对照。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.vertical, 16)
                } else {
                    Text(chapterText)
                        .font(.bookSerif(size: 14.5))
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 12)
                }
            }
        }
        .onAppear {
            if !didSeedInitialChapter, let first = activeBook {
                didSeedInitialChapter = true
                let maxIdx = max(0, first.sortedChapters.count - 1)
                chapterIndex = min(max(0, syncChapterWithPrimary ? primaryChapterIndex : first.currentChapterIndex), maxIdx)
            }
        }
        .onChange(of: primaryChapterIndex) { _, newIdx in
            if syncChapterWithPrimary, let secondBook = activeBook {
                chapterIndex = min(max(0, newIdx), max(0, secondBook.sortedChapters.count - 1))
            }
        }
        .onChange(of: syncChapterWithPrimary) { _, enabled in
            if enabled, let secondBook = activeBook {
                chapterIndex = min(max(0, primaryChapterIndex), max(0, secondBook.sortedChapters.count - 1))
            }
        }
        .task(id: "\(activeBook?.id.uuidString ?? "none")-\(chapterIndex)") {
            await loadActiveChapter()
        }
    }

    private func loadActiveChapter() async {
        guard let secondBook = activeBook else {
            chapterText = ""
            return
        }
        let sorted = secondBook.sortedChapters
        let safeIdx = min(max(0, chapterIndex), max(0, sorted.count - 1))
        guard sorted.indices.contains(safeIdx) else {
            chapterText = ""
            return
        }
        let ch = sorted[safeIdx]
        if let cached = ch.cachedContent, !cached.isEmpty {
            chapterText = cached
            return
        }
        isLoading = true
        defer { isLoading = false }
        let descriptor = BookDescriptor(book: secondBook)
        let meta = ch.meta
        switch secondBook.sourceType {
        case .localTXT:
            chapterText = (try? await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)) ?? ""
        case .localEPUB:
            chapterText = (try? await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)) ?? ""
        default:
            chapterText = ""
        }
    }
}
