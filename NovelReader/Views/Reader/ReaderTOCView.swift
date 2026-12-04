import SwiftUI

struct ReaderTOCView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings

    let chapters: [Chapter]
    let currentChapterIndex: Int
    var canBatchCache: Bool = false
    var isBatchCaching: Bool = false
    var batchCacheCompleted: Int = 0
    var batchCacheTotal: Int = 0
    var onBatchCache: ((Int?) -> Void)? = nil
    var onCancelBatchCache: (() -> Void)? = nil
    let onSelectChapter: (Int) -> Void

    @State private var isReversed = false
    @State private var searchText = ""

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    private var displayedChapters: [Chapter] {
        let base = isReversed ? Array(chapters.reversed()) : chapters
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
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

                            if chapter.isCached {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .listRowBackground(isCurrent ? palette.accent.opacity(0.08) : palette.cardSurface)
                    .id(chapter.index)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .studyCanvas(palette)
                .onAppear {
                    proxy.scrollTo(currentChapterIndex, anchor: .center)
                }
            }
            .navigationTitle("目录（共 \(chapters.count) 章）")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "筛选章节")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isReversed ? "正序" : "倒序") {
                        isReversed.toggle()
                    }
                    .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if canBatchCache {
                            if isBatchCaching {
                                Button("停止 \(batchCacheCompleted)/\(batchCacheTotal)") {
                                    onCancelBatchCache?()
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.accent)
                            } else {
                                Menu {
                                    Button("缓存后 50 章") { onBatchCache?(50) }
                                    Button("缓存全本剩余章节") { onBatchCache?(nil) }
                                } label: {
                                    Image(systemName: "arrow.down.circle")
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                        Button("关闭") { dismiss() }
                            .foregroundStyle(palette.inkPrimary)
                    }
                }
            }
        }
    }
}
