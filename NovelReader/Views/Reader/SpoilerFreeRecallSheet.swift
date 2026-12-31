import SwiftData
import SwiftUI

/// Half/full-screen spoiler-free recall sheet launched from double-tap word selection:
/// shows character profile + timeline (if known up to current chapter), first appearance,
/// and chronological prior mentions strictly within `0...currentChapterIndex`.
struct SpoilerFreeRecallSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let query: String
    let book: Book
    let chapters: [Chapter]
    let currentChapterIndex: Int
    var currentChapterVisibleText: String? = nil
    let onJumpToChapter: (Int, Int) -> Void

    @State private var result: SpoilerFreeRecallResult? = nil
    @State private var isLoading = true
    @State private var matchedCharacter: BookCharacterEntry? = nil
    @State private var characterMilestones: [CharacterTimelineMilestone] = []

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    spoilerShieldBanner

                    if let character = matchedCharacter {
                        characterTimelineCard(character)
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(palette.accent)
                            Text("正在检索前 \(currentChapterIndex + 1) 章中「\(query)」的出场记录...")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .studyCard(palette, cornerRadius: 16)
                    } else if let result {
                        if let first = result.firstAppearance {
                            firstAppearanceCard(first, totalHits: result.totalOccurrences, chapterCount: result.totalMatchedChapters)

                            if result.hits.count > 1 {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("前文出场记录（按时间顺序）")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkSecondary)

                                    ForEach(result.hits) { hit in
                                        hitRow(hit)
                                    }
                                }
                                .padding(14)
                                .studyCard(palette, cornerRadius: 16)
                            }
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.title2)
                                    .foregroundStyle(palette.inkMuted)
                                Text("在已缓存的前 \(result.scannedChapterCount) 章中未找到「\(query)」")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.inkSecondary)
                                Text("在线书籍仅检索已读/已缓存章节；如需更完整溯源，可先离线缓存前文。")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                            .padding(.horizontal, 16)
                            .studyCard(palette, cornerRadius: 16)
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("前文溯源 · \(query)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }
            .task {
                await runRecall()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var spoilerShieldBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text("防剧透护盾已开启 · 仅检索第 1—\(currentChapterIndex + 1) 章，不触碰后续剧情")
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func characterTimelineCard(_ entry: BookCharacterEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("人物志档案", systemImage: "person.text.rectangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                Text("首见第 \(entry.firstSeenChapterIndex + 1) 章 · 近见第 \(entry.lastSeenChapterIndex + 1) 章")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            Text(entry.name)
                .font(.bookSerif(size: 18, weight: .bold))
                .foregroundStyle(palette.inkPrimary)

            if !entry.aliasList.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(entry.aliasList, id: \.self) { alias in
                            Text(alias)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.cardElevated, in: Capsule())
                        }
                    }
                }
            }

            if !entry.summary.isEmpty {
                Text(entry.summary)
                    .font(.caption)
                    .lineSpacing(4)
                    .foregroundStyle(palette.inkSecondary)
            }

            if !characterMilestones.isEmpty {
                Divider().opacity(0.35)
                Text("出场时间轴")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(characterMilestones) { milestone in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 6, height: 6)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("第 \(milestone.chapterIndex + 1) 章")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(palette.accent)
                                if !milestone.summary.isEmpty {
                                    Text(milestone.summary)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func firstAppearanceCard(_ hit: SpoilerFreeRecallHit, totalHits: Int, chapterCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("首次出场", systemImage: "flag.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                Text("前文共现 \(totalHits) 次 · 跨 \(chapterCount) 章")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            Text(hit.chapterTitle.isEmpty ? "第 \(hit.chapterIndex + 1) 章" : hit.chapterTitle)
                .font(.bookSerif(size: 15.5, weight: .bold))
                .foregroundStyle(palette.inkPrimary)

            Text(highlightedSnippet(hit.snippet))
                .font(.caption)
                .lineSpacing(4.5)
                .foregroundStyle(palette.inkSecondary)

            Button {
                dismiss()
                onJumpToChapter(hit.chapterIndex, hit.charOffset)
            } label: {
                Label("前往该处核对", systemImage: "arrow.uturn.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func hitRow(_ hit: SpoilerFreeRecallHit) -> some View {
        Button {
            dismiss()
            onJumpToChapter(hit.chapterIndex, hit.charOffset)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(hit.chapterTitle.isEmpty ? "第 \(hit.chapterIndex + 1) 章" : hit.chapterTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(hit.occurrenceCount) 处")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.accent)
                }
                Text(highlightedSnippet(hit.snippet))
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func highlightedSnippet(_ snippet: String) -> AttributedString {
        var attr = AttributedString(snippet)
        let needle = settings.chineseScriptMode(for: book.id).convert(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return attr }
        var cursor = attr.startIndex
        while let range = attr[cursor...].range(of: needle, options: .caseInsensitive) {
            attr[range].foregroundColor = palette.accent
            attr[range].font = .caption.bold()
            cursor = range.upperBound
        }
        return attr
    }

    private func runRecall() async {
        isLoading = true
        defer { isLoading = false }

        let allChars = BookCharacterStore.entries(bookID: book.id, throughChapterIndex: currentChapterIndex, in: modelContext)
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let hit = allChars.first(where: {
            $0.name.lowercased() == cleanQuery
                || $0.aliasList.contains(where: { $0.lowercased() == cleanQuery })
                || $0.name.lowercased().contains(cleanQuery)
        }) {
            matchedCharacter = hit
            characterMilestones = BookCharacterStore.timeline(for: hit, throughChapterIndex: currentChapterIndex)
        }

        let inputs = chapters.enumerated().map { position, ch in
            SpoilerFreeRecallService.ChapterInput(
                position: position,
                meta: ChapterMeta(index: ch.index, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength),
                cachedContent: ch.cachedContent
            )
        }
        result = await SpoilerFreeRecallService.search(
            query: query,
            ceilingChapterIndex: currentChapterIndex,
            bookDescriptor: BookDescriptor(book: book),
            chapters: inputs,
            scriptMode: settings.chineseScriptMode(for: book.id),
            currentChapterVisibleText: currentChapterVisibleText
        )
    }
}
