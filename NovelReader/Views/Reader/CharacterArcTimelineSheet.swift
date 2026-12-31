import SwiftUI

/// Interactive timeline sheet showing every chapter where a character (with aliases) or clue appears,
/// defaulting to spoiler-free mode (`0...currentChapterIndex`).
struct CharacterArcTimelineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let entityName: String
    let aliases: [String]
    let currentChapterIndex: Int
    var currentChapterVisibleText: String? = nil
    let onJumpToChapter: (Int, Int) -> Void

    @State private var includeFutureChapters = false
    @State private var appearances: [CharacterArcAppearance] = []
    @State private var isScanning = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var keywords: [String] {
        [entityName] + aliases
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("「\(entityName)」出场脉络")
                            .font(.bookSerif(size: 18, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(includeFutureChapters ? "已解锁全书检索（含未读章节）" : "防剧透模式 · 仅检索截至第 \(currentChapterIndex + 1) 章")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Spacer()
                    Toggle("含后续章", isOn: $includeFutureChapters)
                        .labelsHidden()
                        .tint(palette.accent)
                        .accessibilityLabel("包含后续未读章节")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if isScanning {
                    ProgressView("正在梳理出场脉络…")
                        .tint(palette.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if appearances.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "timeline.selection")
                            .font(.largeTitle)
                            .foregroundStyle(palette.inkMuted)
                        Text("在已缓存章节中未找到「\(entityName)」")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        Text("在线书籍请先缓存章节，本地书籍会自动检索全文。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                } else {
                    List {
                        ForEach(appearances) { item in
                            Button {
                                dismiss()
                                onJumpToChapter(item.chapterIndex, item.firstMatchOffset)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(item.chapterTitle)
                                            .font(.bookSerif(size: 15, weight: .semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("出现 \(item.mentionCount) 次")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                    Text(item.snippet)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(3)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .studyCard(palette, cornerRadius: 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("角色视角跳读")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .task(id: includeFutureChapters) {
                await runScan()
            }
        }
    }

    private func runScan() async {
        isScanning = true
        defer { isScanning = false }
        let sorted = book.sortedChapters
        let limit: Int? = includeFutureChapters ? nil : currentChapterIndex
        let descriptor = BookDescriptor(book: book)
        let sourceType = book.sourceType

        var inputs: [CharacterArcFilterEngine.ChapterInput] = []
        inputs.reserveCapacity(sorted.count)
        for (pos, ch) in sorted.enumerated() {
            if let limit, pos > limit { continue }
            if !includeFutureChapters, pos == currentChapterIndex, let visibleText = currentChapterVisibleText {
                if !visibleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    inputs.append(.init(index: pos, title: ch.title, text: visibleText))
                }
                continue
            }
            if let cached = ch.cachedContent, !cached.isEmpty {
                inputs.append(.init(index: pos, title: ch.title, text: cached))
            } else if sourceType == .localTXT {
                let text = (try? await LocalTXTProvider().fetchContent(for: descriptor, chapter: ch.meta)) ?? ""
                if !text.isEmpty {
                    inputs.append(.init(index: pos, title: ch.title, text: text))
                }
            } else if sourceType == .localEPUB {
                let text = (try? await LocalEPUBProvider().fetchContent(for: descriptor, chapter: ch.meta)) ?? ""
                if !text.isEmpty {
                    inputs.append(.init(index: pos, title: ch.title, text: text))
                }
            }
        }

        let kw = keywords
        appearances = await Task.detached(priority: .userInitiated) {
            CharacterArcFilterEngine.scanAppearances(
                keywords: kw,
                chapters: inputs,
                throughChapterIndex: limit
            )
        }.value
    }
}
