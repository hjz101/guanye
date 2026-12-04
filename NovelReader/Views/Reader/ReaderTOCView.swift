import SwiftUI

struct ReaderTOCView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let chapters: [Chapter]
    let currentChapterIndex: Int
    var isRefreshing: Bool = false
    var refreshMessage: String? = nil
    var onRefreshTOC: (() -> Void)? = nil
    var cachedIndicesOverride: Set<Int>? = nil
    var isAudioBook: Bool = false
    let onSelectChapter: (Int) -> Void

    @State private var isReversed = false
    @State private var searchText = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var displayedChapters: [Chapter] {
        let base = isReversed ? Array(chapters.reversed()) : chapters
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let msg = refreshMessage, !msg.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: msg.contains("失败") ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.caption2)
                            .foregroundStyle(palette.accent)
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(palette.cardElevated.opacity(0.6))
                    .transition(.opacity)
                }

                ScrollViewReader { proxy in
                    List(displayedChapters) { chapter in
                        let isCurrent = chapter.index == currentChapterIndex
                        Button {
                            onSelectChapter(chapter.index)
                        } label: {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", chapter.index + 1))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(isCurrent ? palette.accent : palette.inkMuted)
                                    .frame(minWidth: 26, alignment: .leading)

                                Text(chapter.title)
                                    .font(isCurrent ? .bookSerif(size: 15.5, weight: .bold) : .body)
                                    .foregroundStyle(isCurrent ? palette.accent : palette.inkPrimary)
                                    .lineLimit(1)

                                Spacer()

                                if chapter.isCached || (cachedIndicesOverride?.contains(chapter.index) == true) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(isAudioBook ? palette.accent : palette.inkMuted)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                        .listRowBackground(isCurrent ? palette.accent.opacity(0.08) : palette.cardSurface)
                        .id(chapter.index)
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .onAppear {
                        proxy.scrollTo(currentChapterIndex, anchor: .center)
                    }
                }
            }
            .studyCanvas(palette)
            .navigationTitle(isAudioBook ? "剧集（共 \(chapters.count) 集）" : "目录（共 \(chapters.count) 章）")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: isAudioBook ? "筛选剧集" : "筛选章节")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isReversed.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isReversed ? palette.accent : palette.inkPrimary)
                    }
                    .accessibilityLabel(isReversed ? "切换正序" : "切换倒序")
                }

                if let onRefreshTOC {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: onRefreshTOC) {
                            if isRefreshing {
                                ProgressView()
                                    .tint(palette.accent)
                                    .scaleEffect(0.8)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.inkPrimary)
                            }
                        }
                        .disabled(isRefreshing)
                        .accessibilityLabel("刷新目录")
                    }
                }
            }
        }
    }
}
