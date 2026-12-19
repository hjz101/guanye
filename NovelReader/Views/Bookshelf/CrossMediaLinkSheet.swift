import SwiftData
import SwiftUI

/// Sheet to link a text novel with its companion audiobook (or vice versa) and jump directly
/// with synchronized chapter/episode progress.
struct CrossMediaLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let sourceBook: Book
    let allBooks: [Book]
    let onRelayOpen: (Book) -> Void

    @State private var store = CrossMediaLinkStore.shared
    @State private var selectedPartnerID: UUID?
    @State private var chapterOffset: Int = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var candidates: [Book] {
        allBooks.filter { candidate in
            candidate.id != sourceBook.id
                && candidate.isInBookshelf
                && (sourceBook.isAudioBook ? !candidate.isAudioBook && !candidate.isMangaBook && !candidate.isVideoBook : candidate.isAudioBook)
        }
        .sorted { $0.lastReadAt > $1.lastReadAt }
    }

    private var currentPartner: Book? {
        guard let id = selectedPartnerID else { return nil }
        return candidates.first { $0.id == id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard

                    if candidates.isEmpty {
                        emptyCandidatesCard
                    } else {
                        candidatePickerCard
                        offsetCard
                        CrossMediaSentenceSyncCard(
                            sourceBook: sourceBook,
                            partnerBook: currentPartner,
                            palette: palette
                        )
                        actionButtons
                    }
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("看听无缝接力")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if let info = store.partnerInfo(for: sourceBook.id) {
                    selectedPartnerID = info.partnerID
                    chapterOffset = sourceBook.isAudioBook ? -info.chapterOffset : info.chapterOffset
                } else {
                    // Auto-suggest a book with matching or overlapping title
                    if let match = candidates.first(where: {
                        $0.title.localizedCaseInsensitiveContains(sourceBook.title)
                            || sourceBook.title.localizedCaseInsensitiveContains($0.title)
                    }) {
                        selectedPartnerID = match.id
                    }
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            Image(systemName: sourceBook.isAudioBook ? "headphones" : "book.pages.fill")
                .font(.title2)
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("当前\(sourceBook.isAudioBook ? "有声书" : "文字书")：《\(sourceBook.title)》")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text("当前进度：第 \(sourceBook.currentChapterIndex + 1) \(sourceBook.isAudioBook ? "集" : "章")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
            }
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var emptyCandidatesCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "link.badge.plus")
                .font(.largeTitle)
                .foregroundStyle(palette.inkMuted)
            Text(sourceBook.isAudioBook ? "书架暂无可绑定的文字小说" : "书架暂无可绑定的有声书")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("请先在书架加入对应的\(sourceBook.isAudioBook ? "文字版小说" : "有声书")，即可一键同步章节与集数进度。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .studyCard(palette, cornerRadius: 16)
    }

    private var candidatePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sourceBook.isAudioBook ? "选择对应的文字版小说" : "选择对应的有声书")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            ForEach(candidates) { candidate in
                let isSelected = (selectedPartnerID == candidate.id)
                Button {
                    selectedPartnerID = candidate.id
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text("\(candidate.author.isEmpty ? "未知作者" : candidate.author) · 当前第 \(candidate.currentChapterIndex + 1) \(candidate.isAudioBook ? "集" : "章")")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(
                        isSelected ? palette.accent.opacity(0.10) : palette.cardElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var offsetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: $chapterOffset, in: -20...20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("章节与集数偏移量：\(chapterOffset >= 0 ? "+\(chapterOffset)" : "\(chapterOffset)")")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("若音频含序言/楔子导致集数比文字多 1，可设为 +1")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                guard let partner = currentPartner else { return }
                let textBook = sourceBook.isAudioBook ? partner : sourceBook
                let audioBook = sourceBook.isAudioBook ? sourceBook : partner
                store.bind(textBookID: textBook.id, audioBookID: audioBook.id, chapterOffset: chapterOffset)
                store.syncProgress(from: sourceBook, to: partner, in: modelContext)
                // Apply sentence-level cue offset / timestamp when subtitle alignment exists for the target chapter.
                let cues = CrossMediaSentenceSyncStore.shared.cues(
                    for: textBook.id,
                    chapterIndex: textBook.currentChapterIndex
                )
                if !cues.isEmpty {
                    if sourceBook.isAudioBook {
                        if let cue = SentenceTextMatcher.cue(at: TimeInterval(audioBook.audioResumeSeconds), in: cues),
                           cue.charOffset >= 0 {
                            textBook.currentCharOffset = cue.charOffset
                            try? modelContext.save()
                        }
                    } else if let ts = SentenceTextMatcher.timestamp(forCharOffset: textBook.currentCharOffset, in: cues) {
                        audioBook.audioResumeSeconds = max(0, Int(ts.rounded()))
                        try? modelContext.save()
                    }
                }
                dismiss()
                onRelayOpen(partner)
            } label: {
                Label(
                    sourceBook.isAudioBook ? "同步进度并切回看文字" : "同步进度并一键去听书",
                    systemImage: sourceBook.isAudioBook ? "book.fill" : "headphones"
                )
                .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .disabled(currentPartner == nil)

            if store.link(for: sourceBook.id) != nil {
                Button(role: .destructive) {
                    store.unlink(bookID: sourceBook.id)
                    selectedPartnerID = nil
                } label: {
                    Text("解除看听绑定")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
