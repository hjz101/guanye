import SwiftUI

extension ReaderView {

    // MARK: - Vertical Continuous Scroll Mode

    func verticalScrollReader(vm: ReaderViewModel) -> some View {
        let cfg = settings.typographyConfig(forBookTitle: book.title)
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
        let paraAnchors = settings.showInlineComments ? vm.chapterComments.paragraphAnchorsByIndex : [:]
        let godAnchors = settings.showInlineComments ? vm.chapterComments.godCommentsByParagraphIndex : [:]
        let renderToken = vm.renderToken
        let scrollAnchor = vm.scrollAnchor

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: settings.paragraphSpacing) {
                    Color.clear.frame(height: 1).id("vertical-chapter-top")

                    // CSS + SVG Driven Chapter Title Header
                    ReaderCSSChapterTitleView(
                        rawTitle: vm.currentChapterTitle,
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
                    .padding(.top, max(12, 16 + css.chapterTitle.margin.top))
                    .padding(.bottom, max(6, css.chapterTitle.margin.bottom - settings.paragraphSpacing))

                ForEach(vm.verticalStyling.paragraphs) { paragraph in
                    verticalParagraphRow(
                        paragraph: paragraph,
                        vm: vm,
                        cfg: cfg,
                        bodyFont: bodyFont,
                        accentColor: accentColor,
                        ttsAccent: ttsAccent,
                        bubbleFill: bubbleFill,
                        bubbleBorder: bubbleBorder,
                        cStyle: cStyle,
                        anchor: paraAnchors[paragraph.id],
                        gods: godAnchors[paragraph.id] ?? []
                    )
                    .id("para-\(paragraph.id)")
                }

                // Completion is visibility of the actual body end, not paragraph creation
                // or chapter loading. The captured render identity rejects stale callbacks.
                Color.clear.frame(height: 1)
                    .id(renderToken)
                    .onScrollVisibilityChange(threshold: 1) { visible in
                        if visible { vm.markVerticalChapterEndVisible(renderToken: renderToken) }
                    }

                // Chapter-level 本章说 card
                Button {
                    activeCommentSelection = vm.commentSelection(for: vm.chapterCommentAnchor())
                } label: {
                    let chapterAnchor = vm.chapterCommentAnchor()
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .foregroundStyle(accentColor)
                        Text(chapterAnchor.count > 0 ? "本章说 · \(chapterAnchor.count) 条热评与书评" : "本章说 · 写下你的本章书评")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(settings.effectiveTextColor)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(settings.effectiveTextColor.opacity(0.5))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(settings.effectiveTextColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 12)

                HStack(spacing: 14) {
                    Button {
                        Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                    } label: {
                        Text("上一章")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(vm.currentChapterIndex == 0 ? palette.inkMuted : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.currentChapterIndex == 0)

                    Button {
                        Task { await vm.goToNextChapter() }
                    } label: {
                        Text(vm.hasNextChapter ? "继续下一章 ›" : "已读至最新章")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(vm.hasNextChapter ? palette.primaryButtonFg : palette.inkMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                vm.hasNextChapter ? palette.accent : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.hasNextChapter)
                }
                .padding(.vertical, 20)
            }
            .padding(.leading, CGFloat(settings.leftMargin))
            .padding(.trailing, CGFloat(settings.rightMargin))
            .padding(.top, CGFloat(settings.topMargin))
            .padding(.bottom, CGFloat(settings.bottomMargin))
        }
        .id(vm.currentChapterIndex)
        .onChange(of: scrollAnchor) { _, anchor in
            scrollVerticalToAnchor(proxy, vm: vm, anchor: anchor)
        }
        .onAppear {
            vm.ensureVerticalStylingCurrent()
            scrollVerticalToAnchor(proxy, vm: vm, anchor: vm.prepareVerticalScrollAnchor())
        }
        .onChange(of: ttsPlayer.currentParagraphIndex) { _, _ in
            if let bodyIdx = activeTTSSpokenParagraphIndex(for: vm) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo("para-\(bodyIdx)", anchor: .center)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            toggleOrDismissHUD()
        }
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
            guard isReaderVisible, settings.effectivePageTurnMode == .vertical, !vm.isPrivacyLocked,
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
        vm: ReaderViewModel,
        cfg: ReaderTypographyConfig,
        bodyFont: Font,
        accentColor: Color,
        ttsAccent: Color,
        bubbleFill: Color,
        bubbleBorder: Color,
        cStyle: CommentStyleThemeConfig,
        anchor: CommentAnchor?,
        gods: [CommentAnchor]
    ) -> some View {
        let idx = paragraph.id
        let renderToken = vm.renderToken
        let para = paragraph.rawText
        let isTTSSpoken = (activeTTSSpokenParagraphIndex(for: vm) == idx)
        let userHiColor: Color? = vm.paragraphHighlights[idx]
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

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 6) {
                Text(paragraph.styledText)
                    .onScrollVisibilityChange(threshold: 1) { visible in
                        if visible, vm.renderToken == renderToken, !vm.isPrivacyLocked {
                            vm.markAIParagraphVisible(idx, text: para)
                        }
                    }
                    .onScrollVisibilityChange(threshold: 0.01) { visible in
                        guard !vm.isPrivacyLocked,
                              let firstVisible = verticalParagraphVisibility.update(
                                paragraphIndex: idx, isVisible: visible,
                                renderToken: renderToken, currentRenderToken: vm.renderToken
                              ), vm.pendingVerticalScrollAnchor == nil else { return }
                        vm.updateVerticalReadingPosition(paragraphIndex: firstVisible, renderToken: renderToken)
                    }
                    .onDisappear {
                        _ = verticalParagraphVisibility.update(
                            paragraphIndex: idx, isVisible: false,
                            renderToken: renderToken, currentRenderToken: vm.renderToken
                        )
                    }
                    .font(bodyFont)
                    .lineSpacing(settings.lineSpacing)
                    .foregroundStyle(settings.effectiveTextColor)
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
                            startTTSForCurrentChapter(vm: vm, startingAt: idx + (vm.currentChapterTitle.isEmpty ? 0 : 1))
                            showQuickToast("已开始本页高亮跟读")
                        } label: {
                            Label("本页高亮跟读", systemImage: "waveform")
                        }
                        Button {
                            startTTSForCurrentChapter(vm: vm, startingAt: idx + (vm.currentChapterTitle.isEmpty ? 0 : 1))
                            showAudioPlayer = true
                        } label: {
                            Label("打开听书播放器", systemImage: "headphones")
                        }
                        Menu("多色划线高亮") {
                            ForEach(HighlightInkColor.allCases) { ink in
                                Button(ink.displayName) {
                                    vm.toggleHighlight(paragraphIndex: idx, paragraphText: para, color: ink)
                                    showQuickToast("已更新「\(ink.displayName)」划线")
                                }
                            }
                        }
                        Button {
                            quoteCardParagraph = SelectedParagraph(index: idx, text: para)
                        } label: {
                            Label("生成金句卡片", systemImage: "rectangle.portrait.on.rectangle.portrait")
                        }
                        Button {
                            activeCommentSelection = vm.commentSelection(for: vm.paragraphCommentAnchor(for: idx, paragraphText: para))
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

                if let anchor, anchor.count >= max(1, cStyle.minHotCommentCount) {
                    let css = cfg.resolvedCSS
                    Button {
                        activeCommentSelection = vm.commentSelection(for: anchor)
                    } label: {
                        ReaderCSSCommentBubbleView(
                            count: anchor.count,
                            block: css.commentBubble,
                            baseFont: cfg.resolvedUIFont(size: cfg.fontSize, weight: .regular),
                            accent: cfg.resolvedAccentUIColor,
                            ink: cfg.resolvedTextUIColor,
                            secondaryInk: cfg.resolvedSecondaryUIColor,
                            paper: cfg.resolvedBackgroundUIColor
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if !gods.isEmpty {
                let css = cfg.resolvedCSS
                ForEach(gods) { god in
                    Button {
                        activeCommentSelection = vm.commentSelection(for: god)
                    } label: {
                        ReaderCSSGodCommentCardView(
                            text: god.previewText,
                            containerBlock: css.godComment,
                            tagBlock: css.godCommentTag,
                            textBlock: css.godCommentText,
                            baseFont: cfg.resolvedUIFont(size: cfg.fontSize, weight: .regular),
                            accent: cfg.resolvedAccentUIColor,
                            ink: cfg.resolvedTextUIColor,
                            secondaryInk: cfg.resolvedSecondaryUIColor,
                            paper: cfg.resolvedBackgroundUIColor
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
