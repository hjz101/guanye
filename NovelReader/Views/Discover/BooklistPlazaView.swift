import SwiftData
import SwiftUI

/// 「书荒广场」Community Booklists & Short Reviews page.
/// Supports browsing, liking, 1-tap aggregated book-source search for any recommended book,
/// and publishing curated bookshelf lists with star ratings & short reviews.
struct BooklistPlazaView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \Book.lastReadAt, order: .reverse) private var allBooks: [Book]

    var initialBooklistID: String? = nil

    @State private var plaza = BooklistPlazaService.shared
    @State private var themeStore = ThemeStoreClient.shared
    @State private var sort: BooklistPlazaSort = .latest
    @State private var query = ""
    @State private var showPublishSheet = false
    @State private var showAuthSheet = false
    @State private var searchBookTitle: String? = nil
    @State private var deepLinkedList: CommunityBooklist? = nil
    @State private var bannerMessage: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var shelfBooks: [Book] {
        allBooks.filter { $0.isInBookshelf && !($0.isPreviewOnly ?? false) && !PrivateBookshelfStore.shared.isPrivate($0.id) }
    }

    var body: some View {
        BooklistPlazaBodyContent(
            plaza: plaza,
            deepLinkedList: deepLinkedList,
            hubUser: themeStore.hubUser,
            sort: $sort,
            query: $query,
            bannerMessage: bannerMessage,
            palette: palette,
            onRefresh: {
                Task { await plaza.fetchBooklists(sort: sort, query: query) }
            },
            onTapBook: { listID, title in
                plaza.recordImport(id: listID)
                searchBookTitle = title
            },
            onToggleLike: { id in
                guard themeStore.hubUser != nil else {
                    showAuthSheet = true
                    return
                }
                Task {
                    do {
                        try await plaza.toggleLike(id: id)
                    } catch {
                        bannerMessage = error.localizedDescription
                    }
                }
            },
            onDelete: { id in
                Task {
                    do {
                        try await plaza.deleteBooklist(id: id)
                        bannerMessage = "已删除书单"
                    } catch {
                        bannerMessage = error.localizedDescription
                    }
                }
            }
        )
        .studyCanvas(palette)
        .navigationTitle("书荒广场")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if themeStore.hubUser == nil {
                        showAuthSheet = true
                    } else {
                        showPublishSheet = true
                    }
                } label: {
                    Label("发布书单", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .task(id: sort) {
            await themeStore.fetchHubCurrentUser(catalogURL: plaza.activeCatalogURL)
            await plaza.fetchBooklists(sort: sort, query: query)
            if let initialBooklistID, deepLinkedList == nil {
                deepLinkedList = try? await plaza.fetchDetail(id: initialBooklistID)
            }
        }
        .sheet(isPresented: $showAuthSheet) {
            ThemeHubAuthSheet(catalogURL: plaza.activeCatalogURL, palette: palette) { _ in
                Task { await plaza.fetchBooklists(sort: sort, query: query) }
            }
        }
        .sheet(isPresented: $showPublishSheet) {
            PublishBooklistSheet(shelfBooks: shelfBooks, palette: palette) { published in
                bannerMessage = "书单「\(published.title)」已发布到书荒广场！"
            }
        }
        .sheet(isPresented: Binding(
            get: { searchBookTitle != nil },
            set: { if !$0 { searchBookTitle = nil } }
        )) {
            if let title = searchBookTitle {
                SourceSearchView(externalSearchKeyword: title, submitToken: UUID())
            }
        }
    }
}

private struct BooklistPlazaBodyContent: View {
    let plaza: BooklistPlazaService
    let deepLinkedList: CommunityBooklist?
    let hubUser: ThemeStoreHubUser?
    @Binding var sort: BooklistPlazaSort
    @Binding var query: String
    let bannerMessage: String?
    let palette: AppSkinPalette
    let onRefresh: () -> Void
    let onTapBook: (String, String) -> Void
    let onToggleLike: (String) -> Void
    let onDelete: (String) -> Void

    private var displayedLists: [CommunityBooklist] {
        var list = plaza.booklists
        if let deep = deepLinkedList, !list.contains(where: { $0.id == deep.id }) {
            list.insert(deep, at: 0)
        }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                searchAndSortBar

                if let bannerMessage {
                    Text(bannerMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 12)
                }

                if let err = plaza.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                }

                if plaza.isLoading && displayedLists.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(palette.accent)
                        Text("正在载入书荒广场…")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(28)
                } else if displayedLists.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "books.vertical")
                            .font(.title2)
                            .foregroundStyle(palette.inkMuted)
                        Text("暂无书单分享")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("点击右上角「发布书单」，把你的高分宝藏书架分享给书友吧。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(28)
                    .studyCard(palette, cornerRadius: 18)
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(displayedLists) { list in
                            booklistCard(list)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable { onRefresh() }
    }

    private var searchAndSortBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.inkMuted)
                TextField("搜书单、书名、作者或标签…", text: $query)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .submitLabel(.search)
                    .onSubmit { onRefresh() }
                if !query.isEmpty {
                    Button {
                        query = ""
                        onRefresh()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 8) {
                ForEach(BooklistPlazaSort.allCases) { item in
                    Button {
                        sort = item
                    } label: {
                        Text(item.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sort == item ? palette.primaryButtonFg : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(sort == item ? palette.accent : palette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
    }

    private func booklistCard(_ list: CommunityBooklist) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(list.title)
                        .font(.headline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("by \(list.authorName) · \(list.booksCount) 本好书")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                Button {
                    onToggleLike(list.id)
                } label: {
                    Label("\(list.likesCount)", systemImage: (list.likedByMe ?? false) ? "heart.fill" : "heart")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle((list.likedByMe ?? false) ? palette.accent : palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !list.tagline.isEmpty {
                Text(list.tagline)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            if !list.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(list.tags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }

            VStack(spacing: 8) {
                ForEach(list.items) { item in
                    Button {
                        onTapBook(list.id, item.title)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("《\(item.title)》")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                if !item.author.isEmpty {
                                    Text(item.author)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if item.rating > 0 {
                                    Text(String(repeating: "★", count: min(5, max(1, Int(item.rating.rounded())))))
                                        .font(.caption2)
                                        .foregroundStyle(palette.accent)
                                }
                                Image(systemName: "magnifyingglass")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            if !item.review.isEmpty {
                                Text(item.review)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let user = hubUser, user.id == list.authorId || user.role == "admin" {
                HStack {
                    Spacer()
                    Button("删除此书单", role: .destructive) {
                        onDelete(list.id)
                    }
                    .font(.caption2)
                }
            }
        }
        .padding(15)
        .studyCard(palette, cornerRadius: 18)
    }
}

private struct PublishBooklistSheet: View {
    @Environment(\.dismiss) private var dismiss

    let shelfBooks: [Book]
    let palette: AppSkinPalette
    let onPublished: (CommunityBooklist) -> Void

    @State private var title = ""
    @State private var tagline = ""
    @State private var tagsText = "完结, 口碑"
    @State private var selectedIDs: Set<UUID> = []
    @State private var isBusy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("书单信息") {
                    TextField("书单标题（如：近三年历史穿越神作）", text: $title)
                    TextField("一句话导语（可选）", text: $tagline)
                    TextField("标签（逗号分隔，最多 6 个）", text: $tagsText)
                }
                .listRowBackground(palette.cardSurface)

                Section("从书架勾选推荐书籍（自动带上星级与短评）") {
                    if shelfBooks.isEmpty {
                        Text("书架暂无可分享书籍")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    } else {
                        ForEach(shelfBooks.prefix(40)) { book in
                            let checked = selectedIDs.contains(book.id)
                            let meta = BookReviewMetaStore.shared.meta(for: book.id)
                            Button {
                                if checked { selectedIDs.remove(book.id) } else { selectedIDs.insert(book.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(checked ? palette.accent : palette.inkMuted)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(book.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text(meta.shortReview.isEmpty ? (book.author.isEmpty ? "本地书籍" : book.author) : meta.shortReview)
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if meta.starRating > 0 {
                                        Text("\(meta.starRating)★")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowBackground(palette.cardSurface)

                if let error {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }
                    .listRowBackground(palette.cardSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .groupedStudyCanvas(palette)
            .foregroundStyle(palette.inkPrimary)
            .tint(palette.accent)
            .navigationTitle("发布私人书单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isBusy ? "发布中…" : "发布") {
                        submit()
                    }
                    .disabled(isBusy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedIDs.isEmpty)
                }
            }
        }
    }

    private func submit() {
        let picked = shelfBooks.filter { selectedIDs.contains($0.id) }
        let items = BooklistPlazaService.buildItems(from: picked)
        let tags = tagsText
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        isBusy = true
        error = nil
        Task {
            do {
                let created = try await BooklistPlazaService.shared.publishBooklist(
                    title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                    tagline: tagline.trimmingCharacters(in: .whitespacesAndNewlines),
                    tags: Array(tags.prefix(6)),
                    items: items
                )
                onPublished(created)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                isBusy = false
            }
        }
    }
}
