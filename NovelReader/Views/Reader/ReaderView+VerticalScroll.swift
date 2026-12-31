import SwiftUI

extension ReaderView {

    // MARK: - Vertical Continuous Scroll Mode

    func verticalScrollReader(vm: ReaderViewModel) -> some View {
        let cfg = vm.activeTypographyConfig
        let titleStyle = cfg.chapterTitleStyle
        let cStyle = cfg.commentStyle
        let css = cfg.resolvedCSS
        let baseUIFont = cfg.resolvedUIFont(size: cfg.fontSize, weight: .regular)
        let bodyFont = Font(baseUIFont)
        let defaultAccent = palette.accent
        let bubbleAlpha = min(max(cStyle.bubbleOpacity, 0.35), 1.0)
        let accentColor = (cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent)
            .opacity(bubbleAlpha)
        let ttsAccent = cfg.ttsHighlightHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent
        let bubbleFill = (cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accentColor.opacity(0.12))
            .opacity(bubbleAlpha)
        let bubbleBorder = (cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accentColor.opacity(0.55))
            .opacity(bubbleAlpha)
        let scrollAnchor = vm.scrollAnchor
        let streamChapters = vm.verticalStreamChapters
        let headChapterIndex = vm.fullAttributedTextChapterIndex ?? vm.verticalHeadSegment?.chapterIndex ?? vm.currentChapterIndex
        let paperBg = settings.effectiveBackgroundColor

        @ViewBuilder
        func chapterSectionContent(segment: ReaderViewModel.VerticalScrollChapterSegment, isHead: Bool, isLastLoaded: Bool) -> some View {
            let paraAnchors = settings.showInlineComments ? segment.comments.paragraphAnchorsByIndex : [:]
            let godAnchors = settings.showInlineComments ? segment.comments.godCommentsByParagraphIndex : [:]
            let maxChapterParaComments = paraAnchors.values.map(\.count).max() ?? 0
            let preloadThreshold = max(0, segment.paragraphs.count - 6)

            if isHead {
                Color.clear.frame(height: 1).id("vertical-chapter-top")
            } else {
                Color.clear.frame(height: 1).id("vertical-chapter-top-\(segment.chapterIndex)")
            }

            // CSS + SVG Driven Chapter Title Header
            ReaderCSSChapterTitleView(
                rawTitle: segment.title,
                splitChapterNumber: titleStyle.splitChapterNumber,
                titleBlock: css.chapterTitle,
                kickerBlock: css.chapterKicker,
                baseFont: baseUIFont,
                fallbackTitleSize: cfg.fontSize + CGFloat(titleStyle.sizeDelta),
                accent: cfg.resolvedAccentUIColor,
                ink: cfg.resolvedTextUIColor,
                secondaryInk: cfg.resolvedSecondaryUIColor,
                paper: cfg.resolvedBackgroundUIColor
            )
            .padding(.top, max(24, (isHead ? 28 : 26) + css.chapterTitle.margin.top))
            .padding(.bottom, max(6, css.chapterTitle.margin.bottom - settings.paragraphSpacing))

            ForEach(segment.paragraphs) { paragraph in
                verticalParagraphRow(
                    paragraph: paragraph,
                    segment: segment,
                    isHeadSegment: isHead,
                    vm: vm,
                    cfg: cfg,
                    css: css,
                    baseUIFont: baseUIFont,
                    bodyFont: bodyFont,
                    accentColor: accentColor,
                    ttsAccent: ttsAccent,
                    bubbleFill: bubbleFill,
                    bubbleBorder: bubbleBorder,
                    cStyle: cStyle,
                    anchor: paraAnchors[paragraph.id],
                    maxChapterParaComments: maxChapterParaComments,
                    gods: godAnchors[paragraph.id] ?? []
                )
                .id(isHead ? "para-\(paragraph.id)" : "ch-\(segment.chapterIndex)-para-\(paragraph.id)")
                .onAppear {
                    if isLastLoaded && paragraph.id >= preloadThreshold && vm.hasMoreVerticalChaptersToAppend {
                        vm.scheduleAppendNextVerticalChapter()
                    }
                }
            }

            // Completion is visibility of the actual body end, not paragraph creation
            // or chapter loading. The captured render identity rejects stale callbacks.
            Color.clear.frame(height: 1)
                .id(segment.renderToken)
                .onScrollVisibilityChange(threshold: 1) { visible in
                    guard visible else { return }
                    if segment.chapterIndex == vm.currentChapterIndex {
                        vm.markVerticalChapterEndVisible(renderToken: vm.renderToken)
                    }
                    if isLastLoaded && vm.hasMoreVerticalChaptersToAppend {
                        vm.scheduleAppendNextVerticalChapter()
                    }
                }

            // Chapter-level 本章说 customizable glass bar with inline hot comment previews
            let chapterAnchor = vm.chapterCommentAnchor(for: segment)
            let localChapterNotes = segment.localNotes.filter { $0.paragraphIndex == -1 }.map(\.content)
            let hotPreviews = segment.comments.hotCommentPreviews(
                limit: cStyle.chapterBar.previewCount,
                localNotes: localChapterNotes
            )
            ChapterEndCommentsGlassCard(
                config: cStyle.chapterBar,
                totalCount: chapterAnchor.count,
                previews: hotPreviews,
                palette: palette,
                paperColor: paperBg,
                inkColor: settings.effectiveTextColor,
                isDark: settings.effectiveIsDark
            ) {
                vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                sheetRouter.present(.comments(vm.commentSelection(for: chapterAnchor)))
            }
            .padding(.top, 14)

            // Clean, breathable inter-chapter hairline divider (replaces clunky prev/next buttons)
            if segment.chapterIndex + 1 < vm.chapters.count {
                verticalInterChapterDivider(completedChapterNumber: segment.chapterIndex + 1)
            }
        }

        let activeMarginWidgets: [ReaderFreeMarginWidget] = {
            if cfg.headerFooterStyle.layoutMode == .freeCanvas {
                return cfg.headerFooterStyle.activeFreeWidgets(isChapterFirstPage: false)
            }
            return cfg.headerFooterStyle.seededFreeWidgetsFromClassic()
        }()
        let hasVisibleHeaderWidgets = activeMarginWidgets.contains { w in
            w.yRatio <= 0.25 && (settings.showFooterTimeAndBattery || cfg.headerFooterStyle.layoutMode == .freeCanvas || !Self.isTimeOrBatteryWidget(w.kind))
        }
        let hasVisibleFooterWidgets = activeMarginWidgets.contains { w in
            w.yRatio >= 0.75 && (settings.showFooterTimeAndBattery || cfg.headerFooterStyle.layoutMode == .freeCanvas || !Self.isTimeOrBatteryWidget(w.kind))
        }
        let headerReserveInset: CGFloat = (!isEditingFreeMargins && hasVisibleHeaderWidgets)
            ? CGFloat(cfg.headerFooterStyle.headerHeight + 6)
            : 0
        let footerReserveInset: CGFloat = (!isEditingFreeMargins && hasVisibleFooterWidgets)
            ? CGFloat(cfg.headerFooterStyle.footerHeight + 6)
            : 0

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: settings.paragraphSpacing) {
                    ForEach(Array(streamChapters.enumerated()), id: \.element.id) { idx, segment in
                        chapterSectionContent(
                            segment: segment,
                            isHead: segment.chapterIndex == headChapterIndex,
                            isLastLoaded: idx == streamChapters.count - 1
                        )
                    }

                    // Stream tail status: seamless auto-stitching indicator, inline retry on error, or book-end card
                    verticalStreamFooter(vm: vm)
                }
                .padding(.leading, CGFloat(settings.leftMargin))
                .padding(.trailing, CGFloat(settings.rightMargin))
                .padding(.top, max(8, CGFloat(settings.topMargin)))
                .padding(.bottom, max(16, CGFloat(settings.bottomMargin + 8)))
                .frame(maxWidth: settings.readerSingleColumnWidthMode.maxContentWidth.map { $0 + CGFloat(settings.leftMargin + settings.rightMargin) } ?? .infinity)
                .frame(maxWidth: .infinity)
            }
            .clipped()
            .padding(.top, headerReserveInset)
            .padding(.bottom, footerReserveInset)
            .scrollPosition($verticalScrollPosition)
            .onScrollGeometryChange(for: VerticalScrollMetrics.self) { geo in
                VerticalScrollMetrics(
                    contentOffsetY: geo.contentOffset.y + geo.contentInsets.top,
                    contentHeight: geo.contentSize.height,
                    containerHeight: geo.containerSize.height
                )
            } action: { _, newMetrics in
                verticalScrollMetricsBox.value = newMetrics
            }
            .onScrollPhaseChange { _, newPhase in
                if newPhase == .interacting && ttsPlayer.isActive {
                    isTTSAutoFollowActive = false
                }
                guard teleprompter.isActive else { return }
                if newPhase == .interacting {
                    teleprompter.pauseTemporarilyForUserTouch()
                } else if newPhase == .idle {
                    teleprompter.scheduleResumeAfterTouch(delaySeconds: 1.2)
                }
            }
            .id(vm.verticalStreamResetToken)
            .onChange(of: scrollAnchor) { _, anchor in
                scrollVerticalToAnchor(proxy, vm: vm, anchor: anchor)
            }
            .onAppear {
                vm.ensureVerticalStylingCurrent()
                scrollVerticalToAnchor(proxy, vm: vm, anchor: vm.prepareVerticalScrollAnchor())
                teleprompter.onTick = { dy in
                    let metrics = verticalScrollMetricsBox.value
                    let maxY = metrics.maxScrollableY
                    let targetY = metrics.contentOffsetY + dy
                    if maxY > 20 && targetY >= maxY - 120 && vm.hasMoreVerticalChaptersToAppend && !teleprompterAdvanceInFlight {
                        teleprompterAdvanceInFlight = true
                        Task { @MainActor in
                            await vm.appendNextVerticalChapterIfNeeded()
                            teleprompterAdvanceInFlight = false
                        }
                    }
                    if maxY > 20 && targetY >= maxY {
                        if !vm.hasMoreVerticalChaptersToAppend {
                            teleprompter.stop()
                        }
                    } else {
                        verticalScrollPosition.scrollTo(y: max(0, targetY))
                    }
                }
            }
            .onDisappear {
                teleprompter.stop()
                vm.cancelVerticalAppend()
            }
            .onChange(of: ttsPlayer.currentParagraphIndex) { _, _ in
                guard isTTSAutoFollowActive else { return }
                if let bodyIdx = activeTTSSpokenParagraphIndex(for: vm) {
                    let targetID = vm.currentChapterIndex == headChapterIndex
                        ? "para-\(bodyIdx)"
                        : "ch-\(vm.currentChapterIndex)-para-\(bodyIdx)"
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(targetID, anchor: .center)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                toggleOrDismissHUD()
            }
            .overlay(alignment: .bottomTrailing) {
                if teleprompter.isActive {
                    TeleprompterControlPill(scroller: teleprompter, palette: palette) {
                        withAnimation(AppMotion.snappy) {
                            teleprompter.stop()
                        }
                    }
                    .padding(.trailing, 18)
                    .padding(.bottom, 26)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(AppMotion.snappy, value: teleprompter.isActive)
            .overlay {
                if !isEditingFreeMargins {
                    VerticalScrollMarginStatusHost(
                        vm: vm,
                        bookTitle: book.title,
                        headerFooter: cfg.headerFooterStyle,
                        textColor: settings.effectiveTextColor,
                        leftMargin: CGFloat(settings.leftMargin),
                        rightMargin: CGFloat(settings.rightMargin),
                        showTimeAndBattery: settings.showFooterTimeAndBattery
                    )
                }
            }
        }
    }

    private static func isTimeOrBatteryWidget(_ kind: ReaderFreeWidgetKind) -> Bool {
        switch kind {
        case .time, .timeWithSeconds, .battery, .batteryPercent, .batteryIconWithNumber, .batteryBar, .timeAndBattery:
            return true
        default:
            return false
        }
    }

    private func verticalInterChapterDivider(completedChapterNumber: Int) -> some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(settings.effectiveTextColor.opacity(0.14))
                .frame(height: 0.5)
            Text("第 \(completedChapterNumber) 章 完")
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(settings.effectiveTextColor.opacity(0.45))
                .fixedSize()
            Rectangle()
                .fill(settings.effectiveTextColor.opacity(0.14))
                .frame(height: 0.5)
        }
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func verticalStreamFooter(vm: ReaderViewModel) -> some View {
        if vm.hasMoreVerticalChaptersToAppend {
            switch vm.verticalNextLoadState {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(palette.accent)
                    Text("正在无缝衔接下一章…")
                        .font(.caption)
                        .foregroundStyle(settings.effectiveTextColor.opacity(0.55))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 8)
            case .failed:
                Button {
                    vm.scheduleAppendNextVerticalChapter(forceRetry: true)
                } label: {
                    Label("下一章加载失败 · 点击重试", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(palette.accent.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            case .idle:
                Color.clear
                    .frame(height: 24)
                    .onAppear {
                        vm.scheduleAppendNextVerticalChapter()
                    }
            }
        } else if !vm.chapters.isEmpty {
            Button {
                sheetRouter.present(.completionCard)
            } label: {
                Text("已读至末章 · 查看阅读纪念卡 ›")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(palette.accent.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
    }

    /// 让滚动视口跟随模型里的字符锚点（恢复、书签与搜索定位都只改偏移）。
    /// 锚点段落尚未注册 id 时 `scrollTo` 是空操作，因此无需额外判空。
    private func scrollVerticalToAnchor(_ proxy: ScrollViewProxy, vm: ReaderViewModel, anchor: ReaderViewModel.ScrollAnchor?) {
        guard let anchor, !vm.isPrivacyLocked, vm.scrollAnchor == anchor,
              vm.renderToken == anchor.renderToken, vm.currentChapterIndex == anchor.chapterIndex else { return }
        // The request owns its offset until applied; top-of-viewport visibility cannot replace it.
        let paragraphIndex = verticalAnchorParagraphIndex(for: vm, charOffset: anchor.charOffset)
        guard let paragraphIndex, paragraphIndex > 0 else {
            guard vm.beginApplyingVerticalScrollAnchor(anchor) else { return }
            // A new ScrollView already starts at the top; an extra scrollTo can replay after the first manual scroll.
            if !anchor.startsNewViewport { proxy.scrollTo("vertical-chapter-top", anchor: .top) }
            vm.didApplyVerticalScrollAnchor(anchor)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard isReaderVisible, settings.effectivePageTurnMode(for: book.id) == .vertical, !vm.isPrivacyLocked,
                  vm.scrollAnchor == anchor, vm.renderToken == anchor.renderToken,
                  vm.currentChapterIndex == anchor.chapterIndex,
                  vm.beginApplyingVerticalScrollAnchor(anchor) else { return }
            proxy.scrollTo("para-\(paragraphIndex)", anchor: .top)
            DispatchQueue.main.async { vm.didApplyVerticalScrollAnchor(anchor) }
        }
    }

    /// 由字符偏移向前找到所属段落的 `.novelParagraphIndex`（标题行与评论行没有该属性，会自动跳过）。
    private func verticalAnchorParagraphIndex(for vm: ReaderViewModel, charOffset: Int) -> Int? {
        let text = vm.fullAttributedText
        guard text.length > 0 else { return nil }
        var cursor = min(max(0, charOffset), text.length - 1)
        while cursor < text.length {
            var effective = NSRange(location: cursor, length: 0)
            let attrs = text.attributes(at: cursor, effectiveRange: &effective)
            if let index = attrs[.novelParagraphIndex] as? Int { return index }
            cursor = max(NSMaxRange(effective), cursor + 1)
        }
        return nil
    }

    @ViewBuilder
    private func verticalParagraphRow(
        paragraph: ReaderParagraphStyler.Paragraph,
        segment: ReaderViewModel.VerticalScrollChapterSegment,
        isHeadSegment: Bool,
        vm: ReaderViewModel,
        cfg: ReaderTypographyConfig,
        css: ResolvedReaderCSS,
        baseUIFont: UIFont,
        bodyFont: Font,
        accentColor: Color,
        ttsAccent: Color,
        bubbleFill: Color,
        bubbleBorder: Color,
        cStyle: CommentStyleThemeConfig,
        anchor: CommentAnchor?,
        maxChapterParaComments: Int,
        gods: [CommentAnchor]
    ) -> some View {
        let idx = paragraph.id
        let renderToken = segment.renderToken
        let para = paragraph.rawText
        let isCurrentChapter = (segment.chapterIndex == vm.currentChapterIndex)
        let bilingualMode = ChapterBilingualStore.shared.mode
        let bilingualTranslation: String? = {
            guard isCurrentChapter, bilingualMode != .off else { return nil }
            let raw = ChapterBilingualStore.shared.translations(for: book.id, chapterText: vm.currentChapterText)[idx]
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }()
        let isTTSSpoken = isCurrentChapter && (activeTTSSpokenParagraphIndex(for: vm) == idx)
        let userHiColor: Color? = segment.highlights[idx]
            .flatMap { UIColor(hexString: $0) }
            .map { Color(uiColor: $0) }
        let showTTSPill = isTTSSpoken && cfg.ttsHighlightStyle == .tintPill
        let showTTSUnderline = isTTSSpoken && cfg.ttsHighlightStyle == .underline
        let showTTSLeftBar = isTTSSpoken && cfg.ttsHighlightStyle == .leftBar
        let hasTint = showTTSPill || userHiColor != nil
        let bgFill: Color = {
            if showTTSPill {
                return ttsAccent.opacity(settings.effectiveIsDark ? 0.28 : 0.16)
            }
            if let userHiColor {
                return userHiColor.opacity(settings.effectiveIsDark ? 0.22 : 0.14)
            }
            return .clear
        }()
        let hotGlowIntensity: Double = {
            guard cfg.immersiveEffects.hotParagraphGlowBarEnabled,
                  let anchor,
                  anchor.count >= max(3, cStyle.minHotCommentCount) else {
                return 0
            }
            return min(1.0, max(0.32, Double(anchor.count) / Double(max(5, maxChapterParaComments))))
        }()
        let activeInlineAnchor: CommentAnchor? = {
            guard let anchor, anchor.count >= max(1, cStyle.minHotCommentCount) else { return nil }
            return anchor
        }()
        let inlineBubbleRender: ReaderCSSCommentBubbleImageCache.BubbleRenderResult? = activeInlineAnchor.map { active in
            ReaderCSSCommentBubbleImageCache.shared.bubbleImage(
                count: active.count,
                block: css.commentBubble,
                baseFont: baseUIFont,
                accent: cfg.resolvedAccentUIColor,
                ink: cfg.resolvedTextUIColor,
                secondaryInk: cfg.resolvedSecondaryUIColor,
                paper: cfg.resolvedBackgroundUIColor
            )
        }

        VStack(alignment: .leading, spacing: 6) {
            Group {
                switch paragraph.immersiveBlock {
                case .dialogueBubble(let bubbleSide, let speaker, _):
                    HStack(alignment: .bottom, spacing: 6) {
                        if bubbleSide == .right, let activeInlineAnchor {
                            verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                        }
                        ReaderDialogueGlassBubbleView(
                            style: cfg.dialogueHighlightStyle,
                            side: bubbleSide,
                            speaker: speaker,
                            tintHex: cfg.dialogueColorHex,
                            accentColor: palette.accent,
                            isDark: settings.effectiveIsDark,
                            inkColor: settings.effectiveTextColor,
                            paperColor: settings.effectiveBackgroundColor
                        ) {
                            styledVerticalParagraphText(
                                paragraph: paragraph,
                                segment: segment,
                                isHeadSegment: isHeadSegment,
                                vm: vm,
                                cfg: cfg,
                                bodyFont: bodyFont,
                                showTTSLeftBar: showTTSLeftBar,
                                hasTint: hasTint,
                                bgFill: bgFill,
                                ttsAccent: ttsAccent,
                                showTTSUnderline: showTTSUnderline,
                                userHiColor: userHiColor
                            )
                        }
                        if bubbleSide == .left, let activeInlineAnchor {
                            verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                        }
                    }
                case .mixedDialogue(let bubbleSide, let speaker, _):
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(paragraph.styledSegments) { seg in
                            let isLastSeg = (seg.id == paragraph.styledSegments.last?.id)
                            if seg.isDialogueBubble {
                                let segText = Text(seg.styledText)
                                    .font(bodyFont)
                                    .tracking(cfg.letterSpacing)
                                    .lineSpacing(max(2, settings.lineSpacing * 0.85))
                                    .foregroundStyle(settings.effectiveTextColor)
                                HStack(alignment: .bottom, spacing: 6) {
                                    if isLastSeg, bubbleSide == .right, let activeInlineAnchor {
                                        verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                                    }
                                    ReaderDialogueGlassBubbleView(
                                        style: cfg.dialogueHighlightStyle,
                                        side: bubbleSide,
                                        speaker: speaker,
                                        tintHex: cfg.dialogueColorHex,
                                        accentColor: palette.accent,
                                        isDark: settings.effectiveIsDark,
                                        inkColor: settings.effectiveTextColor,
                                        paperColor: settings.effectiveBackgroundColor
                                    ) {
                                        segText
                                    }
                                    if isLastSeg, bubbleSide == .left, let activeInlineAnchor {
                                        verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                                    }
                                }
                            } else {
                                VerticalInlineBubbleParagraphView(
                                    styledText: seg.styledText,
                                    bodyFont: bodyFont,
                                    baseUIFont: baseUIFont,
                                    lineSpacing: settings.lineSpacing,
                                    letterSpacing: cfg.letterSpacing,
                                    textColor: settings.effectiveTextColor,
                                    bubbleRender: isLastSeg ? inlineBubbleRender : nil,
                                    onTapBubble: isLastSeg ? activeInlineAnchor.map { active in
                                        {
                                            vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                                            sheetRouter.present(.comments(vm.commentSelection(for: active)))
                                        }
                                    } : nil,
                                    onTapBody: { toggleOrDismissHUD() }
                                )
                            }
                        }
                    }
                    .onScrollVisibilityChange(threshold: 1) { visible in
                        guard visible, !vm.isPrivacyLocked else { return }
                        let expectedToken = vm.verticalStreamChapters.first(where: { $0.chapterIndex == segment.chapterIndex })?.renderToken
                        if expectedToken == renderToken {
                            vm.markAIParagraphVisible(idx, text: para, chapterIndex: segment.chapterIndex)
                        }
                    }
                    .onScrollVisibilityChange(threshold: 0.01) { visible in
                        handleVerticalStreamParagraphVisibility(
                            vm: vm,
                            segment: segment,
                            paragraphIndex: idx,
                            isVisible: visible,
                            renderToken: renderToken
                        )
                    }
                    .onDisappear {
                        handleVerticalStreamParagraphVisibility(
                            vm: vm,
                            segment: segment,
                            paragraphIndex: idx,
                            isVisible: false,
                            renderToken: renderToken
                        )
                    }
                case .thoughtBubble:
                    HStack(alignment: .bottom, spacing: 6) {
                        ReaderThoughtGlassBubbleView(
                            isDark: settings.effectiveIsDark,
                            accent: palette.accent,
                            inkColor: settings.effectiveTextColor
                        ) {
                            styledVerticalParagraphText(
                                paragraph: paragraph,
                                segment: segment,
                                isHeadSegment: isHeadSegment,
                                vm: vm,
                                cfg: cfg,
                                bodyFont: bodyFont,
                                showTTSLeftBar: showTTSLeftBar,
                                hasTint: hasTint,
                                bgFill: bgFill,
                                ttsAccent: ttsAccent,
                                showTTSUnderline: showTTSUnderline,
                                userHiColor: userHiColor
                            )
                        }
                        if let activeInlineAnchor {
                            verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                        }
                    }
                case .systemHUDCard:
                    HStack(alignment: .bottom, spacing: 6) {
                        ReaderSystemHUDGlassCardView(
                            isDark: settings.effectiveIsDark,
                            accent: palette.accent,
                            inkColor: settings.effectiveTextColor
                        ) {
                            styledVerticalParagraphText(
                                paragraph: paragraph,
                                segment: segment,
                                isHeadSegment: isHeadSegment,
                                vm: vm,
                                cfg: cfg,
                                bodyFont: bodyFont,
                                showTTSLeftBar: showTTSLeftBar,
                                hasTint: hasTint,
                                bgFill: bgFill,
                                ttsAccent: ttsAccent,
                                showTTSUnderline: showTTSUnderline,
                                userHiColor: userHiColor
                            )
                        }
                        if let activeInlineAnchor {
                            verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                        }
                    }
                case .letterCard:
                    HStack(alignment: .bottom, spacing: 6) {
                        ReaderLetterGlassCardView(
                            isDark: settings.effectiveIsDark,
                            accent: palette.accent,
                            inkColor: settings.effectiveTextColor
                        ) {
                            styledVerticalParagraphText(
                                paragraph: paragraph,
                                segment: segment,
                                isHeadSegment: isHeadSegment,
                                vm: vm,
                                cfg: cfg,
                                bodyFont: bodyFont,
                                showTTSLeftBar: showTTSLeftBar,
                                hasTint: hasTint,
                                bgFill: bgFill,
                                ttsAccent: ttsAccent,
                                showTTSUnderline: showTTSUnderline,
                                userHiColor: userHiColor
                            )
                        }
                        if let activeInlineAnchor {
                            verticalCommentBubbleButton(anchor: activeInlineAnchor, segmentIndex: segment.chapterIndex, vm: vm, css: css, baseUIFont: baseUIFont, cfg: cfg)
                        }
                    }
                case .poetryCard:
                    ReaderPoetryGlassCardView(
                        isDark: settings.effectiveIsDark,
                        accent: palette.accent,
                        inkColor: settings.effectiveTextColor
                    ) {
                        styledVerticalParagraphText(
                            paragraph: paragraph,
                            segment: segment,
                            isHeadSegment: isHeadSegment,
                            vm: vm,
                            cfg: cfg,
                            bodyFont: bodyFont,
                            showTTSLeftBar: showTTSLeftBar,
                            hasTint: hasTint,
                            bgFill: bgFill,
                            ttsAccent: ttsAccent,
                            showTTSUnderline: showTTSUnderline,
                            userHiColor: userHiColor
                        )
                    }
                case .sceneTransition(let label):
                    ReaderSceneTransitionPillView(
                        label: label,
                        isDark: settings.effectiveIsDark,
                        accent: palette.accent,
                        inkColor: settings.effectiveTextColor
                    )
                case nil:
                    decoratedVerticalParagraph(
                        idx: idx,
                        renderToken: renderToken,
                        para: para,
                        segment: segment,
                        isHeadSegment: isHeadSegment,
                        vm: vm,
                        showTTSLeftBar: showTTSLeftBar,
                        hasTint: hasTint,
                        bgFill: bgFill,
                        ttsAccent: ttsAccent,
                        showTTSUnderline: showTTSUnderline,
                        userHiColor: userHiColor
                    ) {
                        VerticalInlineBubbleParagraphView(
                            styledText: paragraph.styledText,
                            bodyFont: bodyFont,
                            baseUIFont: baseUIFont,
                            lineSpacing: settings.lineSpacing,
                            letterSpacing: cfg.letterSpacing,
                            textColor: settings.effectiveTextColor,
                            bubbleRender: inlineBubbleRender,
                            onTapBubble: activeInlineAnchor.map { active in
                                {
                                    vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                                    sheetRouter.present(.comments(vm.commentSelection(for: active)))
                                }
                            },
                            onTapBody: { toggleOrDismissHUD() }
                        )
                    }
                }
            }
            .modifier(ReaderHotParagraphGlowBarModifier(intensity: hotGlowIntensity, accent: palette.accent, isDark: settings.effectiveIsDark))

            if bilingualMode == .bilingual, let bilingualTranslation {
                Text(bilingualTranslation)
                    .font(Font(cfg.resolvedUIFont(size: max(11, cfg.fontSize * 0.86), weight: .regular)))
                    .tracking(cfg.letterSpacing * 0.7)
                    .lineSpacing(max(2, settings.lineSpacing * 0.72))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.top, 2)
                    .padding(.bottom, 2)
            }

            if !gods.isEmpty {
                ForEach(Array(gods.prefix(max(1, cStyle.godCommentMaxCount)))) { god in
                    Button {
                        vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                        sheetRouter.present(.comments(vm.commentSelection(for: god)))
                    } label: {
                        ReaderCSSGodCommentCardView(
                            text: god.previewText,
                            containerBlock: css.godComment,
                            tagBlock: css.godCommentTag,
                            textBlock: css.godCommentText,
                            baseFont: baseUIFont,
                            accent: cfg.resolvedAccentUIColor,
                            ink: cfg.resolvedTextUIColor,
                            secondaryInk: cfg.resolvedSecondaryUIColor,
                            paper: cfg.resolvedBackgroundUIColor,
                            maxLines: cStyle.godCommentMaxLines
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func styledVerticalParagraphText(
        paragraph: ReaderParagraphStyler.Paragraph,
        segment: ReaderViewModel.VerticalScrollChapterSegment,
        isHeadSegment: Bool,
        vm: ReaderViewModel,
        cfg: ReaderTypographyConfig,
        bodyFont: Font,
        showTTSLeftBar: Bool,
        hasTint: Bool,
        bgFill: Color,
        ttsAccent: Color,
        showTTSUnderline: Bool,
        userHiColor: Color?
    ) -> some View {
        decoratedVerticalParagraph(
            idx: paragraph.id,
            renderToken: segment.renderToken,
            para: paragraph.rawText,
            segment: segment,
            isHeadSegment: isHeadSegment,
            vm: vm,
            showTTSLeftBar: showTTSLeftBar,
            hasTint: hasTint,
            bgFill: bgFill,
            ttsAccent: ttsAccent,
            showTTSUnderline: showTTSUnderline,
            userHiColor: userHiColor
        ) {
            let bilingualMode = ChapterBilingualStore.shared.mode
            let translatedOnlyText: String? = {
                guard segment.chapterIndex == vm.currentChapterIndex, bilingualMode == .translatedOnly else { return nil }
                let raw = ChapterBilingualStore.shared.translations(for: book.id, chapterText: vm.currentChapterText)[paragraph.id]
                let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmed.isEmpty ? nil : trimmed
            }()
            Group {
                if let translatedOnlyText {
                    Text(translatedOnlyText)
                } else {
                    Text(paragraph.styledText)
                }
            }
            .font(bodyFont)
            .tracking(cfg.letterSpacing)
            .lineSpacing(paragraph.immersiveBlock != nil ? max(2, settings.lineSpacing * 0.85) : settings.lineSpacing)
            .foregroundStyle(settings.effectiveTextColor)
        }
    }

    @ViewBuilder
    private func decoratedVerticalParagraph<Content: View>(
        idx: Int,
        renderToken: UUID,
        para: String,
        segment: ReaderViewModel.VerticalScrollChapterSegment,
        isHeadSegment: Bool,
        vm: ReaderViewModel,
        showTTSLeftBar: Bool,
        hasTint: Bool,
        bgFill: Color,
        ttsAccent: Color,
        showTTSUnderline: Bool,
        userHiColor: Color?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .onScrollVisibilityChange(threshold: 1) { visible in
                guard visible, !vm.isPrivacyLocked else { return }
                let expectedToken = vm.verticalStreamChapters.first(where: { $0.chapterIndex == segment.chapterIndex })?.renderToken
                if expectedToken == renderToken {
                    vm.markAIParagraphVisible(idx, text: para, chapterIndex: segment.chapterIndex)
                }
            }
            .onScrollVisibilityChange(threshold: 0.01) { visible in
                handleVerticalStreamParagraphVisibility(
                    vm: vm,
                    segment: segment,
                    paragraphIndex: idx,
                    isVisible: visible,
                    renderToken: renderToken
                )
            }
            .onDisappear {
                handleVerticalStreamParagraphVisibility(
                    vm: vm,
                    segment: segment,
                    paragraphIndex: idx,
                    isVisible: false,
                    renderToken: renderToken
                )
            }
            .padding(.leading, showTTSLeftBar ? 10 : (hasTint ? 6 : 0))
            .padding(.trailing, hasTint ? 6 : 0)
            .padding(.vertical, hasTint ? 3 : 0)
            .background(bgFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(alignment: .leading) {
                if showTTSLeftBar {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(ttsAccent.opacity(0.88))
                        .frame(width: 3)
                        .padding(.vertical, 2)
                }
            }
            .overlay(alignment: .bottom) {
                if showTTSUnderline {
                    Rectangle()
                        .fill(ttsAccent.opacity(0.82))
                        .frame(height: 1.8)
                        .padding(.horizontal, 2)
                } else if let userHiColor {
                    Rectangle()
                        .fill(userHiColor.opacity(0.68))
                        .frame(height: 1.4)
                        .padding(.horizontal, 4)
                }
            }
            .contextMenu {
                Button {
                    vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                    startTTSForCurrentChapter(vm: vm, startingAt: idx + (segment.title.isEmpty ? 0 : 1))
                    showQuickToast("已开始本页高亮跟读")
                } label: {
                    Label("本页高亮跟读", systemImage: "waveform")
                }
                Button {
                    vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                    startTTSForCurrentChapter(vm: vm, startingAt: idx + (segment.title.isEmpty ? 0 : 1))
                    showAudioPlayer = true
                } label: {
                    Label("打开听书播放器", systemImage: "headphones")
                }
                Button {
                    openCharacterQuickLookup(for: para, vm: vm)
                } label: {
                    Label("速查本段人物", systemImage: "person.text.rectangle")
                }
                Menu("多色划线高亮") {
                    ForEach(HighlightInkColor.allCases) { ink in
                        Button(ink.displayName) {
                            vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                            vm.toggleHighlight(paragraphIndex: idx, paragraphText: para, color: ink)
                            showQuickToast("已更新「\(ink.displayName)」划线")
                        }
                    }
                }
                Button {
                    sheetRouter.present(.vocabulary(term: String(para.prefix(40)), context: para))
                } label: {
                    Label("翻译并收入生词本", systemImage: "character.book.closed")
                }
                Button {
                    sheetRouter.present(.quoteCard(SelectedParagraph(index: idx, text: para)))
                } label: {
                    Label("生成金句卡片", systemImage: "rectangle.portrait.on.rectangle.portrait")
                }
                Button {
                    vm.activateScrolledVerticalChapter(to: segment.chapterIndex)
                    sheetRouter.present(.comments(vm.commentSelection(for: vm.paragraphCommentAnchor(for: idx, paragraphText: para))))
                } label: {
                    Label("写段评 / 查看批注", systemImage: "text.bubble")
                }
                Button {
                    UIPasteboard.general.string = para
                    showQuickToast("已复制该段正文")
                } label: {
                    Label("复制本段", systemImage: "doc.on.doc")
                }
                Button {
                    vm.addQuickReplaceRule(for: para)
                    showQuickToast("已加入正文净化规则")
                } label: {
                    Label("一键净化此句", systemImage: "wand.and.stars")
                }
            }
    }

    private func verticalCommentBubbleButton(
        anchor: CommentAnchor,
        segmentIndex: Int,
        vm: ReaderViewModel,
        css: ResolvedReaderCSS,
        baseUIFont: UIFont,
        cfg: ReaderTypographyConfig
    ) -> some View {
        Button {
            vm.activateScrolledVerticalChapter(to: segmentIndex)
            sheetRouter.present(.comments(vm.commentSelection(for: anchor)))
        } label: {
            ReaderCSSCommentBubbleView(
                count: anchor.count,
                block: css.commentBubble,
                baseFont: baseUIFont,
                accent: cfg.resolvedAccentUIColor,
                ink: cfg.resolvedTextUIColor,
                secondaryInk: cfg.resolvedSecondaryUIColor,
                paper: cfg.resolvedBackgroundUIColor
            )
        }
        .buttonStyle(.plain)
    }

    private func handleVerticalStreamParagraphVisibility(
        vm: ReaderViewModel,
        segment: ReaderViewModel.VerticalScrollChapterSegment,
        paragraphIndex: Int,
        isVisible: Bool,
        renderToken: UUID
    ) {
        guard !vm.isPrivacyLocked else { return }
        let mountedChapters = vm.verticalStreamChapters
        let expectedToken = mountedChapters.first(where: { $0.chapterIndex == segment.chapterIndex })?.renderToken
        let mountedSet = Set(mountedChapters.map(\.chapterIndex))
        guard let active = verticalParagraphVisibilityBox.value.updateStream(
            chapterIndex: segment.chapterIndex,
            paragraphIndex: paragraphIndex,
            isVisible: isVisible,
            segmentRenderToken: renderToken,
            expectedSegmentRenderToken: expectedToken,
            streamResetToken: vm.verticalStreamResetToken,
            mountedChapterIndices: mountedSet
        ), vm.pendingVerticalScrollAnchor == nil else { return }

        if active.chapterIndex != vm.currentChapterIndex {
            vm.activateScrolledVerticalChapter(
                to: active.chapterIndex,
                initialParagraphIndex: active.paragraphIndex
            )
        }
        let activeToken = mountedChapters.first(where: { $0.chapterIndex == active.chapterIndex })?.renderToken ?? vm.renderToken
        vm.updateVerticalReadingPosition(paragraphIndex: active.paragraphIndex, renderToken: activeToken)
    }
}

/// Isolates `@Observable` `ReaderViewModel` reading-progress reads (`currentPageIndex`,
/// `currentVerticalParagraphIndex`, `currentCharOffset`) strictly to the 20pt margin status chrome
/// so 120Hz vertical scrolling never invalidates `ReaderView` or re-diffs `LazyVStack` paragraphs.
private struct VerticalScrollMarginStatusHost: View {
    let vm: ReaderViewModel
    let bookTitle: String
    let headerFooter: ReaderHeaderFooterConfig
    let textColor: Color
    let leftMargin: CGFloat
    let rightMargin: CGFloat
    let showTimeAndBattery: Bool

    var body: some View {
        ReaderMarginStatusOverlay(
            headerFooter: headerFooter,
            displayContext: ReaderMarginDisplayContext(
                bookTitle: bookTitle,
                chapterTitle: vm.currentChapterTitle,
                pageIndex: vm.currentPageIndex,
                pageCount: max(1, vm.pageSlices.count),
                chapterIndex: vm.currentChapterIndex,
                totalChapters: max(1, vm.chapters.count),
                chapterProgressText: vm.chapterProgressText,
                sessionReadingMinutes: ReaderStatusTicker.shared.snapshot.sessionReadingMinutes,
                remainingChapterMinutes: max(1, Int(ceil(Double(max(1, vm.pageSlices.count - vm.currentPageIndex)) * 0.5))),
                chapterProgressFractionOverride: vm.verticalChapterProgressFraction
            ),
            textColor: textColor,
            leftMargin: leftMargin,
            rightMargin: rightMargin,
            showTimeAndBattery: showTimeAndBattery
        )
    }
}
