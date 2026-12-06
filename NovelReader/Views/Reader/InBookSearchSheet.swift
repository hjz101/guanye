import SwiftUI

struct InBookSearchMatch: Identifiable, Sendable {
    let id = UUID()
    let chapterIndex: Int
    let chapterTitle: String
    /// Ordinal of the match within its chapter (search results come from raw text).
    let occurrenceOrdinal: Int
    let needle: String
    let snippet: String
}

/// Searches all local or cached chapters of the active book and jumps directly to the matching sentence offset.
struct InBookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let chapters: [Chapter]
    let onSelectMatch: (InBookSearchMatch) -> Void

    @State private var query = ""
    @State private var matches: [InBookSearchMatch] = []
    @State private var isSearching = false
    @State private var searchedOnce = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                palette.canvasGradient.ignoresSafeArea()

                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(palette.inkMuted)
                        TextField("搜索书内人物、伏笔或关键词...", text: $query)
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            .onSubmit {
                                Task { await runSearch() }
                            }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        Button("搜索") {
                            Task { await runSearch() }
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .studyCard(palette, cornerRadius: 16)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if isSearching {
                        Spacer()
                        ProgressView("正在检索全书章节...")
                        Spacer()
                    } else if matches.isEmpty {
                        Spacer()
                        VStack(spacing: 8) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.largeTitle)
                                .foregroundStyle(palette.inkMuted)
                            Text(searchedOnce ? "未找到匹配段落" : "本地书籍支持全本检索，在线书籍支持已缓存章节检索")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        Spacer()
                    } else {
                        List(matches) { item in
                            Button {
                                onSelectMatch(item)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(item.chapterTitle)
                                            .font(.bookSerif(size: 14.5, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("第 \(item.chapterIndex + 1) 章")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                    Text(highlightedSnippet(item.snippet, keyword: query))
                                        .font(.caption)
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(3)
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(palette.cardSurface)
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle("书内搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkPrimary)
                }
            }
        }
    }

    private func highlightedSnippet(_ snippet: String, keyword: String) -> AttributedString {
        var attr = AttributedString(snippet)
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attr }
        var searchStart = attr.startIndex
        while let range = attr[searchStart...].range(of: needle, options: .caseInsensitive) {
            attr[range].foregroundColor = palette.accent
            attr[range].font = .caption.bold()
            searchStart = range.upperBound
        }
        return attr
    }

    private func runSearch() async {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return }
        isSearching = true
        searchedOnce = true
        defer { isSearching = false }

        let descriptor = BookDescriptor(book: book)
        let chapterPayload: [(meta: ChapterMeta, cached: String?)] = chapters.map {
            (
                ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength),
                $0.cachedContent
            )
        }

        let found = await Task.detached(priority: .userInitiated) { () -> [InBookSearchMatch] in
            var results: [InBookSearchMatch] = []
            let txtProvider = LocalTXTProvider()
            let epubProvider = LocalEPUBProvider()

            for entry in chapterPayload {
                if results.count >= 120 { break }
                let text: String
                if let cached = entry.cached, !cached.isEmpty {
                    text = cached
                } else if descriptor.sourceType == .localTXT {
                    text = (try? await txtProvider.fetchContent(for: descriptor, chapter: entry.meta)) ?? ""
                } else if descriptor.sourceType == .localEPUB {
                    text = (try? await epubProvider.fetchContent(for: descriptor, chapter: entry.meta)) ?? ""
                } else {
                    continue
                }

                let nsText = text as NSString
                var searchRange = NSRange(location: 0, length: nsText.length)
                var perChapterCount = 0
                while perChapterCount < 4, results.count < 120 {
                    let hit = nsText.range(of: needle, options: [.caseInsensitive], range: searchRange)
                    guard hit.location != NSNotFound else { break }
                    let snippetStart = max(0, hit.location - 20)
                    let snippetEnd = min(nsText.length, NSMaxRange(hit) + 45)
                    let snippet = nsText
                        .substring(with: NSRange(location: snippetStart, length: snippetEnd - snippetStart))
                        .replacingOccurrences(of: "\n", with: " ")
                    results.append(InBookSearchMatch(
                        chapterIndex: entry.meta.index,
                        chapterTitle: entry.meta.title,
                        occurrenceOrdinal: perChapterCount,
                        needle: needle,
                        snippet: (snippetStart > 0 ? "…" : "") + snippet + (snippetEnd < nsText.length ? "…" : "")
                    ))
                    let nextLoc = NSMaxRange(hit)
                    if nextLoc >= nsText.length { break }
                    searchRange = NSRange(location: nextLoc, length: nsText.length - nextLoc)
                    perChapterCount += 1
                }
            }
            return results
        }.value

        matches = found
    }
}
