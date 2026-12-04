import SwiftUI

/// Displays Legado 3.0 `exploreUrl` categories/rankings and paginated book lists for a given book source.
struct SourceExploreView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let source: LegadoBookSource

    @State private var kinds: [LegadoExploreKind] = []
    @State private var selectedKind: LegadoExploreKind?
    @State private var books: [SearchBookResult] = []
    @State private var currentPage = 1
    @State private var isLoadingKinds = false
    @State private var isLoadingBooks = false
    @State private var errorMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isLoadingKinds {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载榜单分类...")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette)
                    } else if kinds.isEmpty {
                        VStack(spacing: 10) {
                            Text("该书源暂无可用的发现分类")
                                .font(.bookSerif(size: 17, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .studyCard(palette)
                    } else {
                        // Category chips strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(kinds.filter { !$0.isHeader }) { kind in
                                    let isSelected = selectedKind?.id == kind.id
                                    Button {
                                        selectedKind = kind
                                        currentPage = 1
                                        Task { await loadBooks(for: kind, page: 1, append: false) }
                                    } label: {
                                        Text(kind.title)
                                            .font(.caption.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .background(isSelected ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: isSelected ? 0 : 0.8))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if isLoadingBooks && books.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在拉取榜单书籍...")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(28)
                            .studyCard(palette)
                        } else if let errorMessage, books.isEmpty {
                            VStack(spacing: 10) {
                                Text(errorMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(.red)
                                    .multilineTextAlignment(.center)
                                if let selectedKind {
                                    Button("重试") {
                                        Task { await loadBooks(for: selectedKind, page: 1, append: false) }
                                    }
                                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .studyCard(palette)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(books) { item in
                                    NavigationLink {
                                        BookDetailView(result: item)
                                    } label: {
                                        exploreBookRow(item)
                                    }
                                    .buttonStyle(.plain)
                                }

                                if let selectedKind, !books.isEmpty {
                                    Button {
                                        currentPage += 1
                                        Task { await loadBooks(for: selectedKind, page: currentPage, append: true) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            if isLoadingBooks { ProgressView() }
                                            Text(isLoadingBooks ? "加载中..." : "加载下一页（第 \(currentPage + 1) 页）")
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                                    .disabled(isLoadingBooks)
                                    .padding(.top, 6)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle(source.bookSourceName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if kinds.isEmpty {
                await loadKinds()
            }
        }
    }

    private func exploreBookRow(_ item: SearchBookResult) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.25, green: 0.34, blue: 0.45), Color(red: 0.14, green: 0.20, blue: 0.29)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                if let cover = item.coverURL, let url = URL(string: cover) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Text(String(item.title.prefix(1)))
                                .font(.bookSerif(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                } else {
                    Text(String(item.title.prefix(1)))
                        .font(.bookSerif(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 54, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func loadKinds() async {
        isLoadingKinds = true
        errorMessage = nil
        defer { isLoadingKinds = false }

        do {
            let loaded = try await LegadoProvider(source: source).fetchExploreKinds()
            kinds = loaded
            if let firstActionable = loaded.first(where: { !$0.isHeader && !$0.url.contains("startBrowser") }) {
                selectedKind = firstActionable
                await loadBooks(for: firstActionable, page: 1, append: false)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadBooks(for kind: LegadoExploreKind, page: Int, append: Bool) async {
        isLoadingBooks = true
        errorMessage = nil
        defer { isLoadingBooks = false }

        do {
            let fetched = try await LegadoProvider(source: source).explore(urlSpec: kind.url, page: page)
            if append {
                let existingIDs = Set(books.map(\.id))
                books.append(contentsOf: fetched.filter { !existingIDs.contains($0.id) })
            } else {
                books = fetched
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
