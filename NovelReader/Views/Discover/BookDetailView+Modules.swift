import SwiftData
import SwiftUI
import UIKit

extension BookDetailView {
    // MARK: - Dynamic Module Feed (Driven by Plan 1 / Plan 3 + Native CSS Order & Visibility)

    func shelfFeedbackPill(_ message: String) -> AnyView {
        AnyView(
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.cardElevated, in: Capsule())
            .transition(.opacity)
        )
    }

    @ViewBuilder
    func moduleFeed(excludingHero: Bool) -> some View {
        let style = resolvedStyle
        let modules = excludingHero
            ? style.orderedVisibleModules.filter { $0 != .hero }
            : style.orderedVisibleModules
        let pairTOCAndComments: Bool = {
            guard style.layoutStyle == .bento || style.layoutStyle == .centered,
                  supportsCommentsCard,
                  let tocIdx = modules.firstIndex(of: .toc),
                  let comIdx = modules.firstIndex(of: .comments),
                  abs(tocIdx - comIdx) == 1,
                  style.tocPreviewCount == 0 else {
                return false
            }
            return true
        }()

        ForEach(modules, id: \.self) { module in
            if pairTOCAndComments && module == .comments {
                EmptyView()
            } else if pairTOCAndComments && module == .toc {
                AnyView(
                    HStack(alignment: .top, spacing: 10) {
                        compactTOCBentoTile
                        compactCommentsBentoTile
                    }
                )
            } else {
                renderModule(module, style: style)
            }
        }
    }

    func renderModule(_ module: BookDetailModuleID, style: ResolvedBookDetailStyle) -> AnyView {
        // iOS 1 MB stack guard: erases each module branch so BookDetailView does not embed
        // 3 static copies of a 34-level 9-way _ConditionalContent tree inside one AnyView.
        switch module {
        case .hero:
            if style.layoutStyle == .centered {
                return AnyView(centeredHeroSection(style: style))
            } else {
                return AnyView(bentoHeroCard(style: style))
            }

        case .customCard:
            if let html = detailConfig.htmlTemplate,
               !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return AnyView(
                    BookDetailSandboxedHTMLCard(
                        htmlTemplate: html,
                        css: detailConfig.customCSS ?? "",
                        values: templateValues,
                        coverURL: activeResult.coverURL,
                        referer: activeResult.sourceIdentifier,
                        height: style.htmlHeight,
                        palette: palette,
                        isDark: colorScheme == .dark
                    )
                )
            }
            return AnyView(EmptyView())

        case .metrics:
            // In centered layout, metrics sit right below the centered title as a sleek glass pill;
            // in bento layout, metrics render as a structured 4-column card.
            if !style.visibleMetrics.isEmpty {
                if style.layoutStyle == .centered {
                    return AnyView(centeredMetricsPill(style: style))
                } else {
                    return AnyView(bentoMetricsCard(style: style))
                }
            }
            return AnyView(EmptyView())

        case .tags:
            if !detailKindTags.isEmpty {
                return AnyView(tagsHorizontalStrip(style: style))
            }
            return AnyView(EmptyView())

        case .toc:
            if isVideoTarget && relatedSeasons.count > 1 {
                return AnyView(
                    VStack(alignment: .leading, spacing: 14) {
                        relatedSeasonsCard
                        tocModuleCard(style: style)
                    }
                )
            }
            return AnyView(tocModuleCard(style: style))

        case .comments:
            if supportsCommentsCard {
                return AnyView(commentsExtensionCard)
            }
            return AnyView(EmptyView())

        case .intro:
            if !activeResult.intro.isEmpty {
                return AnyView(introModuleCard(style: style))
            }
            return AnyView(EmptyView())

        case .characters:
            return AnyView(aiCharactersModuleCard)

        case .sources:
            if discoveredSources.count > 1 {
                return AnyView(alternateSourcesCard)
            }
            return AnyView(EmptyView())
        }
    }

    // MARK: - Plan 1: Centered Editorial Hero

    func centeredHeroSection(style: ResolvedBookDetailStyle) -> some View {
        let shelfBook = existingBook
        return VStack(spacing: 12) {
            detailCover
                .frame(width: 128, height: 176)
                .matchedTransitionSource(id: "detail-cover-\(activeResult.id)", in: detailNamespace)
                .bookTransitionAnchor(
                    sourceID: "detail-cover-\(activeResult.id)",
                    bookID: shelfBook?.id ?? fallbackAnchorBookID,
                    landingStyle: .pushForward,
                    isActive: shelfBook != nil,
                    hideDuringTransition: false
                )
                .overlay(alignment: .leading) {
                    LinearGradient(
                        colors: [.white.opacity(0.22), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 7)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .shadow(color: palette.shelfShadow, radius: 14, y: 8)
                .padding(.top, 4)

            VStack(spacing: 5) {
                Text(activeResult.title)
                    .font(.bookSerif(size: 22, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 6) {
                    authorActionLabel
                    Text("·")
                        .foregroundStyle(palette.inkMuted)
                    Text(primaryCategorySubtitle)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    func centeredMetricsPill(style: ResolvedBookDetailStyle) -> some View {
        let items = metricDisplayItems(style: style)
        return Group {
            if !items.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        if idx > 0 {
                            Rectangle()
                                .fill(palette.cardBorder.opacity(0.7))
                                .frame(width: 0.7, height: 14)
                                .padding(.horizontal, 10)
                        }
                        metricItemView(item, centered: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .liquidGlassSurface(palette, in: Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    // MARK: - Plan 3: Modular Bento Identity Card

    func bentoHeroCard(style: ResolvedBookDetailStyle) -> some View {
        let shelfBook = existingBook
        return styledCardContainer {
            HStack(alignment: .top, spacing: 14) {
                detailCover
                    .frame(width: 90, height: 124)
                    .matchedTransitionSource(id: "detail-cover-\(activeResult.id)", in: detailNamespace)
                    .bookTransitionAnchor(
                        sourceID: "detail-cover-\(activeResult.id)",
                        bookID: shelfBook?.id ?? fallbackAnchorBookID,
                        landingStyle: .pushForward,
                        isActive: shelfBook != nil,
                        hideDuringTransition: false
                    )

                VStack(alignment: .leading, spacing: 6) {
                    if let badge = detailRankBadge {
                        rankBadgePill(badge, style: style)
                    } else {
                        Text(activeResult.sourceName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }

                    Text(activeResult.title)
                        .font(.bookSerif(size: 20, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)

                    HStack(spacing: 5) {
                        authorActionLabel
                        if !primaryCategorySubtitle.isEmpty {
                            Text("·")
                                .foregroundStyle(palette.inkMuted)
                            Text(primaryCategorySubtitle)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 2)

                    HStack(spacing: 6) {
                        if detailRankBadge != nil {
                            Button {
                                showSourcePicker = true
                            } label: {
                                compactChip(activeResult.sourceName, highlighted: false)
                            }
                            .buttonStyle(.plain)
                        }
                        if let words = detailWordCount, style.isMetricVisible(.words) {
                            compactChip(words, highlighted: false)
                        }
                        if let status = detailStatus, style.isMetricVisible(.status) {
                            compactChip(status, highlighted: false)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    func bentoMetricsCard(style: ResolvedBookDetailStyle) -> some View {
        let items = metricDisplayItems(style: style)
        return Group {
            if !items.isEmpty {
                styledCardContainer(padding: 12) {
                    HStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            if idx > 0 {
                                Rectangle()
                                    .fill(palette.cardBorder.opacity(0.65))
                                    .frame(width: 0.6, height: 26)
                            }
                            metricItemView(item, centered: false)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    func metricItemView(_ item: MetricDisplayItem, centered: Bool) -> some View {
        let label = Group {
            if centered {
                HStack(spacing: 3) {
                    Text(item.primary)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(item.id == .sources ? palette.accent : palette.inkPrimary)
                    if let sub = item.inlineNote {
                        Text(sub)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    if item.id == .sources {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.accent.opacity(0.8))
                    }
                }
                .lineLimit(1)
            } else {
                VStack(spacing: 3) {
                    HStack(spacing: 2) {
                        Text(item.primary)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(item.id == .sources ? palette.accent : palette.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if item.id == .sources {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(palette.accent.opacity(0.8))
                        }
                    }
                    Text(item.secondary)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
        }

        switch item.id {
        case .sources:
            Button {
                showSourcePicker = true
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换备选书源")
        case .chapters:
            Button {
                if chapters.isEmpty && !isLoadingChapters {
                    triggerManualTOCReload()
                } else if !chapters.isEmpty {
                    showFullTOC = true
                }
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        default:
            label
        }
    }

    // MARK: - Tags, Intro, TOC, Comments, Sources, AI Characters

    func tagsHorizontalStrip(style: ResolvedBookDetailStyle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(detailKindTags, id: \.self) { tag in
                    if tag == detailRankBadge {
                        rankBadgePill(tag, style: style)
                    } else {
                        Text(tag)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(palette.cardElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    func introModuleCard(style: ResolvedBookDetailStyle) -> some View {
        let isUseWeb = BookDetailUseWebIntroHelper.isUseWeb(activeResult.intro)
        let parsedHTML: (bodyText: String, buttons: [BookDetailUseHTMLButton])? =
            (!isUseWeb && BookDetailUseWebIntroHelper.isUseHTML(activeResult.intro))
                ? BookDetailUseWebIntroHelper.parseUseHTML(activeResult.intro)
                : nil
        let displayIntro = parsedHTML?.bodyText ?? activeResult.intro
        return styledCardContainer {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("简介")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if !isUseWeb && displayIntro.count > 72 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { introExpanded.toggle() }
                        } label: {
                            HStack(spacing: 3) {
                                Text(introExpanded ? "收起" : "展开")
                                    .font(.caption.weight(.medium))
                                Image(systemName: introExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .frame(minWidth: 44, minHeight: 28, alignment: .trailing)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isUseWeb {
                    BookDetailUseWebIntroView(
                        rawIntro: activeResult.intro,
                        palette: palette,
                        isDark: colorScheme == .dark
                    )
                } else {
                    Text(displayIntro)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .lineSpacing(5)
                        .lineLimit(introExpanded ? nil : style.introLineLimit)
                        .onTapGesture {
                            if displayIntro.count > 72 {
                                withAnimation(.easeInOut(duration: 0.2)) { introExpanded.toggle() }
                            }
                        }

                    if let buttons = parsedHTML?.buttons, !buttons.isEmpty {
                        BookDetailUseHTMLButtonsBar(
                            buttons: buttons,
                            palette: palette,
                            isRunning: isLoadingChapters
                        ) { tapped in
                            Task { await executeUseHTMLButtonAction(tapped) }
                        }
                    }
                }
            }
        }
    }

    func tocModuleCard(style: ResolvedBookDetailStyle) -> some View {
        styledCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    if chapters.isEmpty && !isLoadingChapters {
                        triggerManualTOCReload()
                    } else if !chapters.isEmpty {
                        showFullTOC = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(isVideoTarget ? "选集" : "目录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if !chapters.isEmpty {
                            Text("共 \(chapters.count) \(expectedMediaCategory.unitLabel)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer(minLength: 6)
                        if isLoadingChapters {
                            AppLoadingIndicator(compact: true)
                        } else {
                            Text(latestChapterDisplay)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        HStack(spacing: 8) {
                            Button("重试解析") { triggerManualTOCReload() }
                                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                            if let src = matchingLegadoSource,
                               !(src.loginUi?.isEmpty ?? true) || !(src.loginUrl?.isEmpty ?? true) {
                                Button("书源登录") { showSourceLogin = true }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                } else if style.tocPreviewCount > 0 && !chapters.isEmpty {
                    let previewItems = quickTOCPreviewEntries(limit: style.tocPreviewCount)
                    Divider().opacity(0.35)
                    VStack(spacing: 0) {
                        ForEach(previewItems, id: \.position) { item in
                            Button {
                                openAtChapter(item.position)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.badge)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(item.isLatest ? palette.accent : palette.inkMuted)
                                        .frame(minWidth: 28, alignment: .leading)
                                    Text(item.chapter.title)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.inkMuted.opacity(0.6))
                                }
                                .frame(minHeight: 34)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    var compactTOCBentoTile: some View {
        Button {
            if chapters.isEmpty && !isLoadingChapters {
                triggerManualTOCReload()
            } else if !chapters.isEmpty {
                showFullTOC = true
            }
        } label: {
            styledCardContainer(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("目录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    Text(chapters.isEmpty ? (isLoadingChapters ? "加载中…" : "点击拉取") : "共 \(chapters.count) 章")
                        .font(.headline.weight(.bold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                    Text(latestChapterDisplay)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    var compactCommentsBentoTile: some View {
        Button {
            triggerDetailCallback(event: "clickCustomButton")
        } label: {
            styledCardContainer(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    Text("书评与源站")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("原站讨论与扩展")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    var commentsExtensionCard: some View {
        Button {
            triggerDetailCallback(event: "clickCustomButton")
        } label: {
            styledCardContainer(padding: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(palette.accent)
                        .frame(width: 34, height: 34)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("书评与源站扩展")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("查看原站书评与读者讨论")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    var aiCharactersModuleCard: some View {
        styledCardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("人物与看点", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if isLoadingAI {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            triggerAICharacterAnalysis()
                        } label: {
                            Text(aiAnalysis == nil ? "AI 梳理" : "重新生成")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let analysis = aiAnalysis {
                    if !analysis.characters.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(analysis.characters) { person in
                                    HStack(spacing: 9) {
                                        Text(String(person.name.prefix(1)))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(palette.accent)
                                            .frame(width: 34, height: 34)
                                            .background(palette.accent.opacity(0.14), in: Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Text(person.name)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(palette.inkPrimary)
                                                Text(person.role)
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(palette.inkMuted)
                                            }
                                            if !person.trait.isEmpty {
                                                Text(person.trait)
                                                    .font(.caption2)
                                                    .foregroundStyle(palette.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.6))
                                }
                            }
                        }
                    }

                    if !analysis.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(analysis.highlights, id: \.self) { point in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle()
                                        .fill(palette.accent)
                                        .frame(width: 4.5, height: 4.5)
                                        .padding(.top, 6)
                                    Text(point)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                }
                            }
                        }
                    }
                } else if let aiErrorMessage {
                    Text(aiErrorMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                } else {
                    Text("按需点击「AI 梳理」，根据简介与目录提炼主要角色和核心看点（不自动消耗额度）。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
    }

    var relatedSeasonsCard: some View {
        styledCardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("同系列选季（共 \(relatedSeasons.count) 季）", systemImage: "film.stack")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if isLoadingSeasons {
                        ProgressView().controlSize(.mini)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(relatedSeasons) { season in
                            Button {
                                guard !season.isCurrent else { return }
                                switchToSeason(season.result)
                            } label: {
                                Text(season.isCurrent ? "\(season.displayLabel) · 当前" : season.displayLabel)
                                    .font(.caption.weight(season.isCurrent ? .semibold : .medium))
                                    .foregroundStyle(season.isCurrent ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(
                                        season.isCurrent ? palette.primaryButtonBg : palette.cardElevated,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            season.isCurrent ? .clear : palette.cardBorder,
                                            lineWidth: 0.7
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    var alternateSourcesCard: some View {
        styledCardContainer(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("切换书源（已聚合 \(discoveredSources.count) 个）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Button("全网找源 ›") {
                        showSourcePicker = true
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(discoveredSources) { candidate in
                            let isSelected = candidate.sourceIdentifier == activeResult.sourceIdentifier
                                && candidate.bookURL == activeResult.bookURL
                            Button {
                                guard !isSelected else { return }
                                switchSource(to: candidate)
                            } label: {
                                Text(candidate.sourceName)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(isSelected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(isSelected ? .clear : palette.cardBorder, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom Floating iOS 27 Liquid Glass Dock

    var bottomLiquidGlassDock: AnyView {
        let shelfBook = existingBook
        return AnyView(
            HStack(spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    if ensureBookInShelf() != nil {
                        withAnimation(AppMotion.snappy) { shelfFeedback = "已加入书架" }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: shelfBook == nil ? "books.vertical.fill" : "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(shelfBook == nil ? "加入书架" : "已在书架")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(shelfBook == nil ? palette.inkPrimary : palette.accent)
                    .frame(minWidth: 58, minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
                .disabled(shelfBook != nil)

                if expectedMediaCategory == .novel {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                        launchTTSFromDetail()
                    } label: {
                        VStack(spacing: 2) {
                            if isStartingTTS {
                                ProgressView().controlSize(.mini).frame(height: 18)
                            } else {
                                Image(systemName: "headphones")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            Text("听书")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 50, minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
                    .disabled(isStartingTTS)
                }

                Button {
                    openPrimaryDestination()
                } label: {
                    Label(primaryOpenLabel, systemImage: primaryOpenIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .liquidGlassSurface(palette, in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        )
    }

    var topMoreMenu: AnyView {
        AnyView(
            Menu {
                Button {
                    showCustomizer = true
                } label: {
                    Label("自定义详情页（CSS / 模板）", systemImage: "slider.horizontal.3")
                }

                Button {
                    toggleQuickLayoutPreset()
                } label: {
                    let next: BookDetailLayoutStyle = resolvedStyle.layoutStyle == .bento ? .centered : .bento
                    Label("切换为「\(next.displayName)」", systemImage: next.systemIcon)
                }

                Button {
                    triggerManualTOCReload()
                } label: {
                    Label("刷新详情与目录", systemImage: "arrow.clockwise")
                }

                Button {
                    UIPasteboard.general.string = "\(activeResult.title) - \(activeResult.author)"
                    withAnimation(AppMotion.snappy) { shelfFeedback = "已复制书名与作者" }
                } label: {
                    Label("复制书名与作者", systemImage: "doc.on.doc")
                }

                if let src = matchingLegadoSource,
                   !(src.loginUi?.isEmpty ?? true) || !(src.loginUrl?.isEmpty ?? true) {
                    Divider()
                    Button {
                        showSourceLogin = true
                    } label: {
                        Label("书源登录 / 配置", systemImage: "person.badge.key")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
            }
            .accessibilityLabel("更多详情页操作")
        )
    }

    // MARK: - Shared UI Sub-helpers

    @ViewBuilder
    var authorActionLabel: some View {
        let name = activeResult.author.isEmpty ? "佚名" : activeResult.author
        if matchingLegadoProvider?.supportsAuthorCallback == true {
            Button {
                triggerDetailCallback(event: "clickAuthor")
            } label: {
                HStack(spacing: 3) {
                    Text(name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.accent.opacity(0.75))
                }
            }
            .buttonStyle(.plain)
        } else {
            Text(name)
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
        }
    }

    func rankBadgePill(_ text: String, style: ResolvedBookDetailStyle) -> some View {
        let bg = BookDetailCSSResolver.color(from: style.rankBadgeBackgroundHex) ?? palette.accent.opacity(0.15)
        let fg = BookDetailCSSResolver.color(from: style.rankBadgeTextHex) ?? palette.accent
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(bg, in: Capsule())
    }

    func compactChip(_ text: String, highlighted: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(highlighted ? palette.accent : palette.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(highlighted ? palette.accent.opacity(0.12) : palette.cardElevated, in: Capsule())
            .lineLimit(1)
    }

    func styledCardContainer<Content: View>(
        padding: CGFloat = 16,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let customBg = BookDetailCSSResolver.color(from: resolvedStyle.cardBackgroundHex)
        let customBorder = BookDetailCSSResolver.color(from: resolvedStyle.cardBorderHex)
        let customBorderWidth = resolvedStyle.cardBorderWidth

        return Group {
            if let customBg {
                content()
                    .padding(padding)
                    .background(customBg, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                            .strokeBorder(customBorder ?? palette.cardBorder, lineWidth: customBorderWidth ?? 0.7)
                    )
            } else {
                content()
                    .padding(padding)
                    .studyCard(palette, cornerRadius: cardRadius, showOrnament: false)
                    .overlay {
                        if let customBorder {
                            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                .strokeBorder(customBorder, lineWidth: customBorderWidth ?? 1.0)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }

    struct MetricDisplayItem {
        let id: BookDetailMetricID
        let primary: String
        let secondary: String
        let inlineNote: String?
    }

    func metricDisplayItems(style: ResolvedBookDetailStyle) -> [MetricDisplayItem] {
        var items: [MetricDisplayItem] = []
        if style.isMetricVisible(.words), let words = detailWordCount, !words.isEmpty {
            items.append(MetricDisplayItem(id: .words, primary: words, secondary: detailStatus ?? "字数", inlineNote: detailStatus))
        }
        if style.isMetricVisible(.chapters) {
            let countText = chapters.isEmpty ? (isLoadingChapters ? "…" : "--") : "\(chapters.count)章"
            items.append(MetricDisplayItem(id: .chapters, primary: countText, secondary: "全部目录", inlineNote: nil))
        }
        if style.isMetricVisible(.sources) {
            let srcPrimary = discoveredSources.count > 1 ? "\(discoveredSources.count)个书源" : activeResult.sourceName
            items.append(MetricDisplayItem(id: .sources, primary: srcPrimary, secondary: "点击换源", inlineNote: nil))
        }
        if style.isMetricVisible(.status) {
            if let book = existingBook, book.currentChapterIndex > 0 {
                items.append(MetricDisplayItem(id: .status, primary: "第\(book.currentChapterIndex + 1)章", secondary: "阅读进度", inlineNote: nil))
            } else {
                items.append(MetricDisplayItem(id: .status, primary: detailStatus ?? mediaKindLabel, secondary: existingBook == nil ? "未入架" : "已在书架", inlineNote: nil))
            }
        }
        return items
    }

    struct QuickTOCItem {
        let position: Int
        let badge: String
        let chapter: ChapterMeta
        let isLatest: Bool
    }

    func quickTOCPreviewEntries(limit: Int) -> [QuickTOCItem] {
        guard limit > 0, !chapters.isEmpty else { return [] }
        if chapters.count <= limit {
            return chapters.enumerated().map { idx, ch in
                QuickTOCItem(position: idx, badge: String(format: "%02d", idx + 1), chapter: ch, isLatest: idx == chapters.count - 1)
            }
        }
        let headCount = max(1, limit - 1)
        var result: [QuickTOCItem] = chapters.prefix(headCount).enumerated().map { idx, ch in
            QuickTOCItem(position: idx, badge: String(format: "%02d", idx + 1), chapter: ch, isLatest: false)
        }
        let lastIdx = chapters.count - 1
        result.append(QuickTOCItem(position: lastIdx, badge: "最新", chapter: chapters[lastIdx], isLatest: true))
        return result
    }

    var detailCover: some View {
        Color.clear
            .overlay {
                if let cover = activeResult.coverURL, !cover.isEmpty {
                    CachedCoverImage(urlString: cover, referer: activeResult.sourceIdentifier) {
                        detailCoverPlaceholder
                    }
                } else {
                    detailCoverPlaceholder
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(AppSkinPalette.covers.highlight.opacity(0.18), lineWidth: 0.6)
            )
            .shadow(color: palette.shelfShadow, radius: 8, y: 4)
    }

    var detailCoverPlaceholder: some View {
        let cloth = AppSkinPalette.covers.cloth(for: activeResult.title)
        return LinearGradient(colors: [cloth.top, cloth.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Text(String(activeResult.title.prefix(1)))
                    .font(.bookSerif(size: 30, weight: .bold))
                    .foregroundStyle(AppSkinPalette.covers.titleInk)
            }
    }

}
