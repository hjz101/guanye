import SwiftUI

extension DiscoverView {

    // MARK: - Shared Storefront Visual Components

    func editorialSpotlightCarousel(
        items: [(book: SearchBookResult, tag: String)],
        subtitlePrefix: String
    ) -> some View {
        let safeIdx = min(spotlightIndex, max(0, items.count - 1))
        let current = items[safeIdx]

        return VStack(spacing: 10) {
            Button {
                openBookDetail(current.book)
            } label: {
                HStack(spacing: 15) {
                    DiscoverHardcoverThumb(
                        title: current.book.title,
                        author: current.book.author,
                        coverURL: current.book.coverURL,
                        referer: current.book.sourceIdentifier,
                        badge: subtitlePrefix,
                        palette: palette
                    )
                    .frame(width: 86, height: 120)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(current.tag)
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.accent, in: Capsule())
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }

                        Text(current.book.title)
                            .font(.appTitle(size: 19, weight: .bold, palette: palette))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)

                        Text(current.book.author)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)

                        if !current.book.intro.isEmpty {
                            Text("“\(current.book.intro)”")
                                .font(.bookSerif(size: 12, weight: .regular))
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(2)
                                .lineSpacing(2)
                        } else if let latest = current.book.latestChapter, !latest.isEmpty {
                            Text("最新：\(latest)")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.accent.opacity(colorScheme == .dark ? 0.16 : 0.08), palette.cardSurface],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(
                            color: palette.shelfShadow,
                            radius: 12,
                            x: 0,
                            y: 6
                        )
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                )
            }
            .id(current.book.id)
            .transition(.opacity)
            .buttonStyle(StudyCardPressStyle())

            if items.count > 1 {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(0..<items.count, id: \.self) { idx in
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    spotlightIndex = idx
                                }
                            } label: {
                                Capsule()
                                    .fill(idx == safeIdx ? palette.accent : palette.inkMuted.opacity(0.35))
                                    .frame(width: idx == safeIdx ? 18 : 6, height: 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            spotlightIndex = (safeIdx + 1) % items.count
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("换一本主推")
                                .font(.caption2.weight(.medium))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(palette.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
            }
        }
    }

    func shelfSectionHeader(
        title: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(palette.accent)
                .frame(width: 3.5, height: 15)

            Text(title)
                .font(.bookSerif(size: 17, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button(action: action) {
                HStack(spacing: 2) {
                    Text(actionTitle)
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
    }

    @ViewBuilder
    func shelfBooksDisplay(
        shelf: DiscoverShelfState,
        useCompactColumns: Bool,
        onRetry: @escaping () -> Void
    ) -> some View {
        if (shelf.isLoading || !shelf.hasLoaded) && shelf.books.isEmpty {
            HStack(spacing: 10) {
                AppLoadingIndicator(compact: true)
                Text("正在拉取「\(shelf.title)」...")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .studyCard(palette, cornerRadius: 16)
            .padding(.horizontal, 18)
        } else if let err = shelf.errorMessage, shelf.books.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
                Spacer()
                Button("重试", action: onRetry)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .studyCard(palette, cornerRadius: 16)
            .padding(.horizontal, 18)
        } else if shelf.books.isEmpty {
            Text("该展柜暂时没有返回书籍")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .studyCard(palette, cornerRadius: 16)
                .padding(.horizontal, 18)
        } else if useCompactColumns {
            // App Store-style 3-Row Horizontal Paged Rank Columns (LazyHStack avoids off-screen cover storms)
            let isWide = horizontalSizeClass == .regular
            let filtered = Self.tasteFilteredShelfBooks(shelf.books)
            let capped = Array(filtered.prefix(isWide ? 18 : 12))
            let columnCount = Int(ceil(Double(capped.count) / 3.0))
            let cardWidth: CGFloat = isWide ? 324 : 286

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(0..<columnCount, id: \.self) { col in
                        let start = col * 3
                        let end = min(start + 3, capped.count)
                        let slice = Array(capped[start..<end])

                        VStack(spacing: 0) {
                            ForEach(Array(slice.enumerated()), id: \.element.id) { localIdx, item in
                                let rank = start + localIdx + 1
                                Button {
                                    openBookDetail(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        Text("\(rank)")
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(rank <= 3 ? palette.accent : palette.inkMuted)
                                            .frame(width: 18)

                                        DiscoverHardcoverThumb(
                                            title: item.title,
                                            author: item.author,
                                            coverURL: item.coverURL,
                                            referer: item.sourceIdentifier,
                                            badge: nil,
                                            palette: palette,
                                            compact: true
                                        )
                                        .equatable()
                                        .frame(width: 42, height: 58)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.title)
                                                .font(.bookSerif(size: 14, weight: .bold))
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(1)
                                            Text(item.author)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(1)
                                            if !item.intro.isEmpty {
                                                Text(item.intro)
                                                    .font(.caption2)
                                                    .foregroundStyle(palette.inkMuted)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .ipadHoverHighlight()

                                if localIdx + 1 < slice.count {
                                    Divider().opacity(0.28).padding(.leading, 28)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(width: cardWidth)
                        .studyCard(palette, cornerRadius: 18)
                    }
                }
                .padding(.horizontal, 18)
            }
        } else {
            // Horizontal 3D Hardcover Gallery Shelf (LazyHStack avoids upfront materialization of off-screen covers)
            let isWide = horizontalSizeClass == .regular
            let coverW: CGFloat = isWide ? 116 : 96
            let coverH: CGFloat = isWide ? 160 : 132
            let filtered = Self.tasteFilteredShelfBooks(shelf.books)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: isWide ? 16 : 13) {
                    ForEach(Array(filtered.prefix(isWide ? 18 : 12).enumerated()), id: \.element.id) { idx, item in
                        Button {
                            openBookDetail(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                DiscoverHardcoverThumb(
                                    title: item.title,
                                    author: item.author,
                                    coverURL: item.coverURL,
                                    referer: item.sourceIdentifier,
                                    badge: idx < 3 ? "TOP \(idx + 1)" : nil,
                                    palette: palette
                                )
                                .equatable()
                                .frame(width: coverW, height: coverH)

                                Text(item.title)
                                    .font(.bookSerif(size: isWide ? 14 : 13, weight: .semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)

                                Text(item.author)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(width: coverW, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .ipadHoverLift()
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    func cleanPaperRankRow(item: SearchBookResult, rank: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(String(format: "%02d", rank))
                .font(.bookSerif(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(rank <= 3 ? palette.accent : palette.inkMuted)
                .frame(width: 26, alignment: .center)

            DiscoverHardcoverThumb(
                title: item.title,
                author: item.author,
                coverURL: item.coverURL,
                referer: item.sourceIdentifier,
                badge: nil,
                palette: palette,
                compact: true
            )
            .frame(width: 48, height: 66)

            VStack(alignment: .leading, spacing: 3.5) {
                Text(item.title)
                    .font(.bookSerif(size: 15.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                } else if let latest = item.latestChapter, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    func loadingPlaceholderCard(text: String) -> some View {
        HStack(spacing: 12) {
            AppLoadingIndicator(compact: true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
            Spacer()
        }
        .padding(20)
        .studyCard(palette, cornerRadius: 18)
    }

    var emptySourcesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(palette.accent)
                Text("尚未启用发现书源")
                    .font(.bookSerif(size: 17.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
            }
            Text("导入带有发现榜单（exploreUrl）的书源 3.0 后，这里会自动并发聚合各源热门展柜；也可点底部右侧放大镜直接搜书。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3.5)
            NavigationLink {
                BookSourceManagerView()
            } label: {
                Label("前往书源管理导入书源", systemImage: "plus.circle.fill")
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .studyCard(palette, cornerRadius: 20)
    }

    // MARK: - Half-Screen Category Sheet (for Single-Source Multi-Shelf Bookstore)

    func categoryPickerSheet(for source: LegadoBookSource) -> some View {
        let rankingList = Self.rankingKinds(in: singleSourceKinds)
        let actionList = singleSourceKinds.filter { kind in
            guard !kind.isHeader && !kind.isSelectFilter && !kind.isTextInput else { return false }
            if kind.isActionButton {
                guard !Self.isModeSwitchButton(kind) else { return false }
                let act = (kind.action ?? "").lowercased()
                if act.contains("searchbook(") || act.contains("refreshexplore()") { return false }
                return true
            }
            return !kind.url.isEmpty && Self.isSettingsActionKind(kind)
        }

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !rankingList.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("榜单与分类（共 \(rankingList.count) 项）")
                                .font(.bookSerif(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(rankingList) { kind in
                                    let isSelected = (focusedKind?.id == kind.id)
                                    Button {
                                        showCategorySheet = false
                                        openFocusedCategory(kind, from: source)
                                    } label: {
                                        Text(kind.title)
                                            .font(.caption.weight(isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .padding(.horizontal, 8)
                                            .background(
                                                isSelected ? palette.accent : palette.cardSurface,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(isSelected ? Color.clear : palette.cardBorder, lineWidth: palette.cardBorderWidth)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if !actionList.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("书源工具与登录")
                                .font(.bookSerif(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(actionList) { kind in
                                    Button {
                                        showCategorySheet = false
                                        let allSelects = singleSourceKinds.filter(\.isSelectFilter)
                                        Task {
                                            if kind.isActionButton {
                                                _ = try? await LegadoProvider(source: source).executeExploreFilterAction(
                                                    kind: kind,
                                                    selectedOption: kind.title,
                                                    allFilters: allSelects,
                                                    executionTimeout: 180
                                                )
                                            } else {
                                                _ = try? await LegadoProvider(source: source).explore(urlSpec: kind.url, page: 1)
                                            }
                                            await loadSingleSourceStorefront(for: source, forceRefresh: true)
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "wrench.and.screwdriver")
                                                .font(.caption2)
                                                .foregroundStyle(palette.accent)
                                            Text(kind.title)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 10)
                                        .studyCard(palette, cornerRadius: 12)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .studyCanvas(palette)
            .navigationTitle("\(Self.shortSourceTitle(source.bookSourceName)) · 全部分类")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
