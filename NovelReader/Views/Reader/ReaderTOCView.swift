import SwiftUI

struct ReaderTOCView: View {
    @Environment(\.dismiss) private var dismiss

    let chapters: [Chapter]
    let currentChapterIndex: Int
    let onSelectChapter: (Int) -> Void

    @State private var isReversed = false
    @State private var searchText = ""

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
                    Button {
                        onSelectChapter(chapter.index)
                    } label: {
                        HStack {
                            Text(chapter.title)
                                .font(.body)
                                .foregroundStyle(chapter.index == currentChapterIndex ? Color.accentColor : Color.primary)
                                .fontWeight(chapter.index == currentChapterIndex ? .semibold : .regular)
                                .lineLimit(1)

                            Spacer()

                            if chapter.isCached {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .id(chapter.index)
                }
                .listStyle(.plain)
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
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
