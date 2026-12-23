import SwiftUI

extension ThemeEditorView {

    // MARK: - Direct-Tap Live Reader Canvas ("点哪改哪" + Real-Time Typography & 4-Way Margins)

    func directTapReaderCanvas(compact: Bool) -> some View {
        let typo = liveTypographyPreset
        let titleStyle = session.draft.chapterTitle
        let css = compiledDraftSnapshot.appearance(for: previewIsDark ? .dark : .light).readerCSS
        let paperBgUI: UIColor = {
            if let linked = session.draft.readerPaper.resolvedPaperHexPair(isDark: previewIsDark),
               let ui = UIColor(hexString: linked.backgroundHex) {
                return ui
            }
            return previewIsDark ? ReaderTheme.dark.backgroundUIColor : ReaderTheme.paper.backgroundUIColor
        }()
        let paperTextUI: UIColor = {
            if let linked = session.draft.readerPaper.resolvedPaperHexPair(isDark: previewIsDark),
               let ui = UIColor(hexString: linked.textHex) {
                return ui
            }
            return previewIsDark ? ReaderTheme.dark.textUIColor : ReaderTheme.paper.textUIColor
        }()
        let paperBgColor = Color(uiColor: paperBgUI)
        let paperTextColor = Color(uiColor: paperTextUI)
        let defaultAccent = previewPalette.accent
        let accentUI = UIColor(defaultAccent)
        let secondaryInkUI = paperTextUI.withAlphaComponent(0.62)
        let resolvedDialogueColor = session.draft.readerPaper.dialogueColorHex
            .flatMap { UIColor(hexString: $0) }
            .map { Color(uiColor: $0) } ?? defaultAccent
        let resolvedTTSColor = session.draft.readerPaper.ttsHighlightHex
            .flatMap { UIColor(hexString: $0) }
            .map { Color(uiColor: $0) } ?? defaultAccent
        let resolvedBgFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
        let hf = session.draft.headerFooter
        let marginTextColor = paperTextColor.opacity(min(max(hf.opacity, 0.2), 0.95))
        let previewFreeWidgets = hf.layoutMode == .freeCanvas ? hf.freeWidgets : hf.seededFreeWidgetsFromClassic()
        let headerPreviewWidgets = previewFreeWidgets.filter { !$0.kind.isBarKind && $0.yRatio < 0.5 }
        let footerPreviewWidgets = previewFreeWidgets.filter { !$0.kind.isBarKind && $0.yRatio >= 0.5 }
        let hasFreeProgressBar = previewFreeWidgets.contains(where: { $0.kind == .progressBar })
        let showPreviewProgressBar = hf.layoutMode == .freeCanvas ? hasFreeProgressBar : (hf.progressBarStyle != .hidden)

        // Scale typography smoothly in compact strip; render 1:1 exact metrics in normal split canvas
        let scale: CGFloat = compact ? 0.78 : 1.0
        let bodyFontSize = CGFloat(typo.fontSize) * scale
        let bodyUIFont: UIFont = {
            if let ps = typo.customFontPostScriptName, !ps.isEmpty,
               let custom = UIFont(name: ps, size: bodyFontSize) {
                return custom
            }
            return typo.fontFamily.uiFont(size: bodyFontSize, weight: .regular)
        }()
        let lineSpace = CGFloat(typo.lineSpacing) * scale
        let paraSpace = CGFloat(typo.paragraphSpacing) * scale
        let kerning = CGFloat(typo.letterSpacing) * scale
        let padTop = CGFloat(typo.verticalMarginTop) * (compact ? 0.35 : 0.65) + 6
        let padBottom = CGFloat(typo.verticalMarginBottom) * (compact ? 0.35 : 0.65) + 6
        let padLeft = CGFloat(typo.resolvedLeftMargin) * scale
        let padRight = CGFloat(typo.resolvedRightMargin) * scale
        let indent = typo.firstLineIndentEnabled ? "　　" : ""

        let para1 = makePreviewParagraph(
            raw: (titleStyle.dropCapEnabled ? "" : indent) + "夜色渐浓，朱雀长街两侧挂满了红彤彤的灯笼，“灯笼亮了。”微风拂过青石板路。",
            dialogueColor: resolvedDialogueColor,
            dropCapEnabled: titleStyle.dropCapEnabled,
            titleStyle: titleStyle,
            baseSize: bodyFontSize,
            defaultAccent: defaultAccent
        )
        let dialogueInlinePara = makePreviewParagraph(
            raw: indent + "“灯笼亮了，今夜朱雀街怕是要起风。”少年轻声道，“无妨，铜鱼符还在袖中，我们静观其变。”",
            dialogueColor: resolvedDialogueColor,
            dropCapEnabled: false,
            titleStyle: titleStyle,
            baseSize: bodyFontSize,
            defaultAccent: defaultAccent
        )
        let para2 = makePreviewParagraph(
            raw: indent + "少年穿行在人潮中，手中握着那枚微温的铜鱼符，听见远处钟声轻轻荡开。",
            dialogueColor: resolvedDialogueColor,
            dropCapEnabled: false,
            titleStyle: titleStyle,
            baseSize: bodyFontSize,
            defaultAccent: defaultAccent
        )

        return ZStack(alignment: .topTrailing) {
            // 1. Tappable Paper + Wallpaper + Procedural Texture Background
            ZStack {
                paperBgColor
                if let resolvedBgFilename, !resolvedBgFilename.isEmpty {
                    ThemeBlurredBackdropView(
                        filename: resolvedBgFilename,
                        blurRadius: session.draft.readerPaper.backgroundBlur,
                        assetStore: themeManager.assetStore,
                        tiled: session.draft.readerPaper.backgroundTileMode
                    )
                    paperBgColor.opacity(min(max(session.draft.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if compact {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { isDeckExpanded = false }
                } else {
                    jumpToModule(.paperAndWallpaper)
                }
            }

            // 2. Real Scrollable Page Specimen with Direct-Tap Hotspots & Auto-Scroll to Active Module
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: compact ? 4 : max(6, paraSpace * 0.6)) {
                        // Header Margin Hotspot (live widgets + height + tap to open fullscreen drag canvas)
                        if !compact {
                            Button {
                                if currentModule == .headerFooter {
                                    showFreeMarginCanvasEditor = true
                                } else {
                                    jumpToModule(.headerFooter)
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    previewMarginBandRow(
                                        widgets: headerPreviewWidgets,
                                        hf: hf,
                                        marginTextColor: marginTextColor,
                                        paperTextColor: paperTextColor,
                                        emptyPlaceholder: "页眉留空 · 点此进入全屏自由排版"
                                    )
                                    .frame(minHeight: max(18, CGFloat(hf.headerHeight) * 0.85))

                                    if hf.showHeaderDivider {
                                        Rectangle().fill(marginTextColor.opacity(0.32)).frame(height: 0.6)
                                    }
                                }
                                .padding(.vertical, 2)
                                .padding(.horizontal, 4)
                                .hotspotHighlight(
                                    active: currentModule == .headerFooter,
                                    tag: currentModule == .headerFooter ? "页眉页脚 · 点此全屏排版" : "页眉页脚",
                                    accent: defaultAccent,
                                    palette: previewPalette
                                )
                            }
                            .buttonStyle(.plain)
                            .id("preview-header")
                        }

                        // Chapter Title Hotspot
                        Button {
                            jumpToModule(.chapterTitle)
                        } label: {
                            ReaderCSSChapterTitleView(
                                rawTitle: "第十二章 朱雀街的灯笼",
                                splitChapterNumber: titleStyle.splitChapterNumber,
                                titleBlock: css.chapterTitle,
                                kickerBlock: css.chapterKicker,
                                baseFont: bodyUIFont,
                                fallbackTitleSize: max(13, bodyFontSize + CGFloat(titleStyle.sizeDelta)),
                                accent: accentUI,
                                ink: paperTextUI,
                                secondaryInk: secondaryInkUI,
                                paper: paperBgUI,
                                compact: compact
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 4)
                            .hotspotHighlight(
                                active: currentModule == .chapterTitle,
                                tag: "章节标题",
                                accent: defaultAccent,
                                palette: previewPalette
                            )
                        }
                        .buttonStyle(.plain)
                        .id("preview-title")

                        // Body Typography + Comment Bubble Row (Bubble gets dedicated >=44x44pt hit target!)
                        HStack(alignment: .bottom, spacing: 4) {
                            Button {
                                jumpToModule(.typography)
                            } label: {
                                Text(para1)
                                    .font(Font(bodyUIFont))
                                    .kerning(kerning)
                                    .lineSpacing(lineSpace)
                                    .foregroundStyle(paperTextColor)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(compact ? 1 : 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(4)
                                    .hotspotHighlight(
                                        active: currentModule == .typography,
                                        tag: "正文排版",
                                        accent: defaultAccent,
                                        palette: previewPalette
                                    )
                            }
                            .buttonStyle(.plain)

                            // Comment Bubble Hotspot (Expanded >= 44x44pt invisible hit zone!)
                            Button {
                                jumpToModule(.commentBubble)
                            } label: {
                                ZStack {
                                    ReaderCSSCommentBubbleView(
                                        count: 12,
                                        block: css.commentBubble,
                                        baseFont: bodyUIFont,
                                        accent: accentUI,
                                        ink: paperTextUI,
                                        secondaryInk: secondaryInkUI,
                                        paper: paperBgUI
                                    )
                                    .padding(4)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                currentModule == .commentBubble ? defaultAccent : defaultAccent.opacity(0.35),
                                                style: StrokeStyle(lineWidth: currentModule == .commentBubble ? 1.5 : 0.8, dash: [3, 2])
                                            )
                                    )
                                }
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                                .overlay(alignment: .bottomTrailing) {
                                    if !compact && currentModule == .commentBubble {
                                        hotspotBadge("段评气泡", accent: defaultAccent, fg: previewPalette.primaryButtonFg)
                                            .offset(x: 4, y: 12)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑段评气泡样式")
                        }
                        .id("preview-typography")

                        // Dedicated Live Dialogue + TTS Follow-Along + Immersive Context Hotspot
                        if !compact {
                            Button {
                                jumpToModule(.dialogueHighlight)
                            } label: {
                                VStack(alignment: .leading, spacing: max(8, paraSpace * 0.7)) {
                                    let activeStyle = session.draft.readerPaper.dialogueHighlightStyle
                                    if activeStyle.usesBlockContainer {
                                        let strip = activeStyle.supportsStripQuotes && session.draft.readerPaper.dialogueBubbleStripQuotes
                                        let rightQuote = strip ? "灯笼亮了，今夜朱雀街怕是要起风。" : "“灯笼亮了，今夜朱雀街怕是要起风。”"
                                        let leftQuote = strip ? "无妨，铜鱼符还在袖中，我们静观其变。" : "“无妨，铜鱼符还在袖中，我们静观其变。”"
                                        ReaderDialogueGlassBubbleView(
                                            style: activeStyle,
                                            side: .right,
                                            speaker: "沈清辞",
                                            tintHex: session.draft.readerPaper.dialogueColorHex,
                                            accentColor: defaultAccent,
                                            isDark: previewIsDark,
                                            compact: true
                                        ) {
                                            Text(rightQuote)
                                                .font(Font(bodyUIFont))
                                                .kerning(kerning)
                                                .lineSpacing(max(2, lineSpace * 0.8))
                                                .foregroundStyle(paperTextColor)
                                        }
                                        ReaderDialogueGlassBubbleView(
                                            style: activeStyle,
                                            side: .left,
                                            speaker: "顾言",
                                            tintHex: session.draft.readerPaper.dialogueColorHex,
                                            accentColor: defaultAccent,
                                            isDark: previewIsDark,
                                            compact: true
                                        ) {
                                            Text(leftQuote)
                                                .font(Font(bodyUIFont))
                                                .kerning(kerning)
                                                .lineSpacing(max(2, lineSpace * 0.8))
                                                .foregroundStyle(paperTextColor)
                                        }
                                    } else {
                                        Text(dialogueInlinePara)
                                            .font(Font(bodyUIFont))
                                            .kerning(kerning)
                                            .lineSpacing(lineSpace)
                                            .foregroundStyle(paperTextColor)
                                            .lineLimit(3)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }

                                    // Live TTS Current-Paragraph Follow-Along Highlight Preview
                                    ttsHighlightPreviewRow(
                                        text: para2,
                                        font: Font(bodyUIFont),
                                        kerning: kerning,
                                        lineSpace: lineSpace,
                                        textColor: paperTextColor,
                                        ttsStyle: session.draft.readerPaper.ttsHighlightStyle,
                                        ttsColor: resolvedTTSColor
                                    )

                                    // Live Immersive Context Badge when any immersive effect is toggled on
                                    let effects = session.draft.readerPaper.immersiveEffects
                                    if effects.systemAndLetterCardsEnabled || effects.thoughtBubblesEnabled || effects.poetryCardsEnabled {
                                        HStack(spacing: 6) {
                                            Image(systemName: "sparkles")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(defaultAccent)
                                            Text(effects.systemAndLetterCardsEnabled
                                                 ? "【系统提示】语境玻璃卡片已启用"
                                                 : (effects.poetryCardsEnabled ? "「诗词典雅排版已启用」" : "（内心独白气泡已启用）"))
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(paperTextColor.opacity(0.82))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(defaultAccent.opacity(previewIsDark ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(defaultAccent.opacity(0.32), lineWidth: 0.8)
                                        )
                                    }
                                }
                                .padding(4)
                                .hotspotHighlight(
                                    active: currentModule == .dialogueHighlight,
                                    tag: "对话与跟读高亮",
                                    accent: defaultAccent,
                                    palette: previewPalette
                                )
                            }
                            .buttonStyle(.plain)
                            .id("preview-dialogue")

                            // God Comment Card Hotspot
                            Button {
                                jumpToModule(.godComment)
                            } label: {
                                let sampleGods = [
                                    "长安夜雨配半枚铜鱼符，氛围感直接拉满！这一幕既收束了前文三十章的暗线，又给下一章朱雀街风波埋下绝妙伏笔。",
                                    "重刷第三遍才发现，开头那声钟响其实已经暗示了背后布局的人。",
                                    "这一段心理描写太克制了，越平静越让人起鸡皮疙瘩。",
                                    "铜鱼符终于亮出来了，下一章怕是要直接摊牌！",
                                    "细节狂魔，连雨夜灯影的呼应都写得严丝合缝。"
                                ]
                                let previewGods = Array(sampleGods.prefix(max(1, session.draft.commentStyle.godCommentMaxCount)))
                                VStack(spacing: 6) {
                                    ForEach(Array(previewGods.enumerated()), id: \.offset) { _, sampleText in
                                        ReaderCSSGodCommentCardView(
                                            text: sampleText,
                                            containerBlock: css.godComment,
                                            tagBlock: css.godCommentTag,
                                            textBlock: css.godCommentText,
                                            baseFont: bodyUIFont,
                                            accent: accentUI,
                                            ink: paperTextUI,
                                            secondaryInk: secondaryInkUI,
                                            paper: paperBgUI,
                                            compact: true,
                                            maxLines: session.draft.commentStyle.godCommentMaxLines
                                        )
                                    }
                                }
                                .padding(2)
                                .hotspotHighlight(
                                    active: currentModule == .godComment,
                                    tag: "神评卡片",
                                    accent: defaultAccent,
                                    palette: previewPalette
                                )
                            }
                            .buttonStyle(.plain)
                            .id("preview-god")

                            // Chapter-End 本章说 Glass Bar Hotspot (Direct-Tap to Customize)
                            Button {
                                jumpToModule(.chapterBar)
                            } label: {
                                ChapterEndCommentsGlassCard(
                                    config: session.draft.commentStyle.chapterBar,
                                    totalCount: 2403,
                                    previews: ChapterEndCommentsGlassCard.samplePreviews,
                                    palette: previewPalette,
                                    paperColor: paperBgColor,
                                    inkColor: paperTextColor,
                                    isDark: previewIsDark,
                                    compact: true
                                )
                                .padding(2)
                                .hotspotHighlight(
                                    active: currentModule == .chapterBar,
                                    tag: "本章说栏",
                                    accent: defaultAccent,
                                    palette: previewPalette
                                )
                            }
                            .buttonStyle(.plain)
                            .id("preview-chapterbar")

                            // Footer Hotspot (reflects live free widgets + footerHeight + progressBarStyle)
                            Button {
                                if currentModule == .headerFooter {
                                    showFreeMarginCanvasEditor = true
                                } else {
                                    jumpToModule(.headerFooter)
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    previewMarginBandRow(
                                        widgets: footerPreviewWidgets,
                                        hf: hf,
                                        marginTextColor: marginTextColor,
                                        paperTextColor: paperTextColor,
                                        emptyPlaceholder: ""
                                    )
                                    .frame(minHeight: max(16, CGFloat(hf.footerHeight) * 0.85))

                                    if showPreviewProgressBar {
                                        let barH = max(1.0, hf.resolvedProgressBarHeight)
                                        let barRadius = hf.resolvedProgressBarCornerRadius
                                        let trackColor = hf.progressBarTrackColorHex
                                            .flatMap { UIColor(hexString: $0) }
                                            .map(Color.init(uiColor:)) ?? marginTextColor.opacity(0.22)
                                        let fillColor = hf.progressBarFillColorHex
                                            .flatMap { UIColor(hexString: $0) }
                                            .map(Color.init(uiColor:)) ?? defaultAccent.opacity(0.82)
                                        let widthRatio = CGFloat(min(max(hf.progressBarWidthRatio, 0.2), 1.0))
                                        GeometryReader { barGeo in
                                            let barW = max(24, barGeo.size.width * widthRatio)
                                            ZStack(alignment: .leading) {
                                                RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                                                    .fill(trackColor)
                                                RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                                                    .fill(fillColor)
                                                    .frame(width: barW * 0.42)
                                                    .shadow(
                                                        color: hf.progressBarStyle == .glowCapsule ? fillColor.opacity(0.55) : .clear,
                                                        radius: 4,
                                                        x: 0,
                                                        y: 0
                                                    )
                                            }
                                            .frame(width: barW, height: barH)
                                            .frame(maxWidth: .infinity, alignment: .center)
                                        }
                                        .frame(height: max(4, barH))
                                    }
                                }
                                .padding(.top, 2)
                                .padding(.horizontal, 4)
                                .hotspotHighlight(
                                    active: currentModule == .headerFooter,
                                    tag: "页脚 · 点此全屏排版",
                                    accent: defaultAccent,
                                    palette: previewPalette
                                )
                            }
                            .buttonStyle(.plain)
                            .id("preview-footer")
                        }
                    }
                    .padding(.top, padTop)
                    .padding(.bottom, padBottom)
                    .padding(.leading, padLeft)
                    .padding(.trailing, padRight)
                }
                .onChange(of: activeModule) { _, newMod in
                    guard let newMod, !compact else { return }
                    let anchorID: String = switch newMod {
                    case .headerFooter: "preview-header"
                    case .chapterTitle: "preview-title"
                    case .typography, .commentBubble: "preview-typography"
                    case .dialogueHighlight: "preview-dialogue"
                    case .godComment: "preview-god"
                    case .chapterBar: "preview-chapterbar"
                    default: "preview-header"
                    }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo(anchorID, anchor: .center)
                    }
                }
            }

            // Corner Direct-Tap Pill for Paper/Wallpaper (or Restore Hint in Compact Mode)
            Button {
                if compact {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { isDeckExpanded = false }
                } else {
                    jumpToModule(.paperAndWallpaper)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: compact ? "arrow.down.left.and.arrow.up.right" : "photo")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(compact ? "展开画布" : "阅读壁纸")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(currentModule == .paperAndWallpaper && !compact ? previewPalette.primaryButtonFg : previewPalette.inkPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    currentModule == .paperAndWallpaper && !compact
                        ? AnyShapeStyle(defaultAccent)
                        : AnyShapeStyle(previewPalette.cardSurface.opacity(0.82)),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    currentModule == .paperAndWallpaper ? defaultAccent : previewPalette.cardBorder,
                    lineWidth: currentModule == .paperAndWallpaper ? 1.8 : 0.8
                )
        )
    }

    // MARK: - Direct-Tap Bookshelf / App Chrome Canvas

    func directTapBookshelfCanvas(compact: Bool) -> some View {
        let p = previewPalette
        let bgFilename = session.draft.chrome.resolvedBackgroundImageFilename(isDark: previewIsDark)
        let radius = CGFloat(min(max(session.draft.chrome.cardCornerRadius, 8), 26))

        return ZStack(alignment: .topTrailing) {
            ZStack {
                LinearGradient(colors: [p.canvasTop, p.canvasBottom], startPoint: .top, endPoint: .bottom)
                if let bgFilename, !bgFilename.isEmpty {
                    ThemeBlurredBackdropView(
                        filename: bgFilename,
                        blurRadius: session.draft.chrome.backgroundBlur,
                        assetStore: themeManager.assetStore
                    )
                    p.canvasTop.opacity(min(max(session.draft.chrome.backgroundOverlayOpacity, 0.15), 0.90))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if compact {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { isDeckExpanded = false }
                } else {
                    jumpToModule(.paperAndWallpaper)
                }
            }

            VStack(spacing: compact ? 6 : 10) {
                // Header + Bookshelf Card Hotspot -> Colors & Glass
                Button {
                    jumpToModule(.colorsAndGlass)
                } label: {
                    VStack(spacing: 8) {
                        HStack {
                            Text("观页 · 书架")
                                .font(.appTitle(size: compact ? 13 : 16, weight: .bold, palette: p))
                                .foregroundStyle(p.inkPrimary)
                            Spacer()
                            HStack(spacing: 10) {
                                ThemeSlotIconView(slot: .bookshelfImport, size: 12, weight: .semibold, explicitPack: session.draft)
                                ThemeSlotIconView(slot: .bookshelfRadar, size: 12, weight: .semibold, explicitPack: session.draft)
                                ThemeSlotIconView(slot: .bookshelfStats, size: 12, weight: .semibold, explicitPack: session.draft)
                            }
                            .foregroundStyle(p.accent)
                        }

                        if !compact {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(p.accent.opacity(0.20))
                                    .frame(width: 34, height: 46)
                                    .overlay(
                                        Image(systemName: "book.closed.fill")
                                            .font(.caption)
                                            .foregroundStyle(p.accent)
                                    )
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("绍宋 · 继续阅读")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(p.inkPrimary)
                                    Text("第 31 章 · 卡片圆角 \(Int(radius))pt · \(session.draft.chrome.glassStyle.displayName)")
                                        .font(.caption2)
                                        .foregroundStyle(p.inkSecondary)
                                        .lineLimit(1)
                                    Capsule()
                                        .fill(p.accent)
                                        .frame(width: 86, height: 4)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(p.cardSurface, in: RoundedRectangle(cornerRadius: radius * 0.75, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: radius * 0.75, style: .continuous)
                                    .strokeBorder(p.cardBorder, lineWidth: p.cardBorderWidth)
                            )
                        }
                    }
                    .padding(6)
                    .hotspotHighlight(
                        active: currentModule == .colorsAndGlass,
                        tag: "配色与玻璃",
                        accent: p.accent,
                        palette: p
                    )
                }
                .buttonStyle(.plain)

                if !compact { Spacer(minLength: 4) }

                // Floating Liquid Glass Dock Hotspot -> 28 Icons
                Button {
                    jumpToModule(.icons)
                } label: {
                    HStack(spacing: 0) {
                        ForEach([ThemeIconSlot.tabBookshelf, .tabDiscover, .tabAICompanion, .tabJournal, .tabSettings, .tabSearch], id: \.self) { slot in
                            VStack(spacing: 2) {
                                ThemeSlotIconView(slot: slot, size: 13, weight: .semibold, explicitPack: session.draft)
                                    .foregroundStyle(slot == .tabBookshelf ? p.accent : p.inkMuted)
                                if !compact {
                                    Text(slot.displayName.replacingOccurrences(of: "底栏 · ", with: ""))
                                        .font(.system(size: 9))
                                        .foregroundStyle(slot == .tabBookshelf ? p.accent : p.inkMuted)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 7)
                    .padding(.horizontal, 6)
                    .liquidGlassSurface(p, in: Capsule(), interactive: false)
                    .hotspotHighlight(
                        active: currentModule == .icons,
                        tag: "全局图标",
                        accent: p.accent,
                        palette: p
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(12)

            if !compact {
                Button {
                    jumpToModule(.paperAndWallpaper)
                } label: {
                    Text("背景壁纸")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.inkPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(p.cardSurface.opacity(0.84), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(p.cardBorder, lineWidth: 0.8)
        )
    }

    // MARK: - Direct-Tap Icons Matrix Canvas

    func directTapIconsCanvas(compact: Bool) -> some View {
        let p = previewPalette
        let slots = Array(ThemeIconSlot.allCases.prefix(compact ? 6 : 12))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("点按任意图标直接替换（共 \(ThemeIconSlot.allCases.count) 槽）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(p.inkSecondary)
                Spacer()
                Text("已改 \(session.draft.iconOverrides.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(p.accent)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
                ForEach(slots) { slot in
                    let customized = (session.draft.iconOverrides[slot.rawValue] != nil)
                    Button {
                        jumpToModule(.icons)
                        editingIconSlot = slot
                    } label: {
                        VStack(spacing: 3) {
                            ThemeSlotIconView(slot: slot, size: 17, weight: .semibold, explicitPack: session.draft)
                                .foregroundStyle(customized ? p.accent : p.inkPrimary)
                                .frame(width: 40, height: 40)
                                .liquidGlassSurface(
                                    p,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous),
                                    interactive: true,
                                    tintOverride: customized ? p.accent.opacity(0.14) : nil
                                )
                            if !compact {
                                Text(slot.displayName.components(separatedBy: "·").last?.trimmingCharacters(in: .whitespaces) ?? slot.displayName)
                                    .font(.system(size: 9))
                                    .foregroundStyle(p.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(p.canvasTop)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(p.cardBorder, lineWidth: 0.8)
        )
    }

    // MARK: - Direct-Tap Settings Cards & Bottom Dock Canvas

    func directTapSettingsCanvas(compact: Bool) -> some View {
        let p = previewPalette
        let bgFilename = session.draft.chrome.resolvedBackgroundImageFilename(isDark: previewIsDark)

        return ZStack(alignment: .topTrailing) {
            ZStack {
                LinearGradient(colors: [p.canvasTop, p.canvasBottom], startPoint: .top, endPoint: .bottom)
                if let bgFilename, !bgFilename.isEmpty {
                    ThemeBlurredBackdropView(
                        filename: bgFilename,
                        blurRadius: session.draft.chrome.backgroundBlur,
                        assetStore: themeManager.assetStore
                    )
                    p.canvasTop.opacity(min(max(session.draft.chrome.backgroundOverlayOpacity, 0.15), 0.90))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if compact {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { isDeckExpanded = false }
                } else {
                    jumpToModule(.paperAndWallpaper)
                }
            }

            VStack(spacing: compact ? 6 : 10) {
                HStack {
                    Text("设置 · 卡片与底栏")
                        .font(.appTitle(size: compact ? 13 : 15, weight: .bold, palette: p))
                        .foregroundStyle(p.inkPrimary)
                    Spacer()
                    Text(session.draft.chrome.settingsCard.iconBadgeStyle.displayName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                }

                // Tappable Settings Card Group -> Settings Cards Module
                Button {
                    jumpToModule(.settingsCards)
                } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            SettingsThemedIconBadge(slot: .settingsTheme, palette: p, explicitPack: session.draft)
                            Text("主题工坊与外观")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(p.settingsTitleColor)
                            Spacer()
                            Text("定制中")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(p.accent)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(p.settingsSubtitleColor.opacity(0.7))
                        }
                        .padding(.vertical, compact ? 4 : 7)

                        if !compact {
                            Divider().opacity(0.24).padding(.leading, 40)
                            HStack(spacing: 10) {
                                SettingsThemedIconBadge(slot: .settingsSources, palette: p, explicitPack: session.draft)
                                Text("开源书源与订阅")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(p.settingsTitleColor)
                                Spacer()
                                Text("12 启用")
                                    .font(.caption2)
                                    .foregroundStyle(p.settingsSubtitleColor)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(p.settingsSubtitleColor.opacity(0.7))
                            }
                            .padding(.vertical, 7)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .groupedStudyCard(p)
                    .hotspotHighlight(
                        active: currentModule == .settingsCards,
                        tag: "栏目卡片",
                        accent: p.accent,
                        palette: p
                    )
                }
                .buttonStyle(.plain)

                if !compact { Spacer(minLength: 2) }

                // Floating Liquid Glass Dock -> Icons / Glass
                Button {
                    jumpToModule(.colorsAndGlass)
                } label: {
                    HStack(spacing: 0) {
                        ForEach([ThemeIconSlot.tabBookshelf, .tabDiscover, .tabAICompanion, .tabJournal, .tabSettings], id: \.self) { slot in
                            VStack(spacing: 2) {
                                ThemeSlotIconView(slot: slot, size: 12, weight: .semibold, explicitPack: session.draft)
                                    .foregroundStyle(slot == .tabSettings ? p.accent : p.inkMuted)
                                if !compact {
                                    Text(slot.displayName.replacingOccurrences(of: "底栏 · ", with: ""))
                                        .font(.system(size: 9))
                                        .foregroundStyle(slot == .tabSettings ? p.accent : p.inkMuted)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .liquidGlassSurface(p, in: Capsule(), interactive: false)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(p.cardBorder, lineWidth: 0.8)
        )
    }

    // MARK: - Helpers

    private func makePreviewParagraph(
        raw: String,
        dialogueColor: Color?,
        dropCapEnabled: Bool,
        titleStyle: ChapterTitleThemeConfig,
        baseSize: CGFloat,
        defaultAccent: Color
    ) -> AttributedString {
        var attr = AttributedString(raw)
        if let dialogueColor {
            for r in TextPaginator.dialogueRanges(in: raw) {
                if let s = AttributedString.Index(r.lowerBound, within: attr),
                   let e = AttributedString.Index(r.upperBound, within: attr) {
                    attr[s..<e].foregroundColor = dialogueColor
                }
            }
        }
        if dropCapEnabled,
           let second = raw.index(raw.startIndex, offsetBy: 1, limitedBy: raw.endIndex),
           let s = AttributedString.Index(raw.startIndex, within: attr),
           let e = AttributedString.Index(second, within: attr) {
            attr[s..<e].font = Font(titleStyle.fontFamily?.uiFont(size: baseSize * 1.45, weight: .bold) ?? liveTypographyPreset.fontFamily.uiFont(size: baseSize * 1.45, weight: .bold))
            attr[s..<e].foregroundColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent
        }
        return attr
    }

    private func hotspotBadge(_ text: String, accent: Color, fg: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(accent, in: Capsule())
    }

    func previewMarginText(for slot: ReaderMarginSlot) -> String {
        switch slot {
        case .none: return ""
        case .bookTitle: return "长安夜雨"
        case .chapterTitle: return "第十二章 朱雀街"
        case .progressPercent: return "38.4%"
        case .pageNumber: return "3 / 9"
        case .time: return "21:30"
        case .battery: return "86%"
        case .timeAndBattery: return "21:30  86%"
        }
    }

    @ViewBuilder
    private func previewMarginBandRow(
        widgets: [ReaderFreeMarginWidget],
        hf: ReaderHeaderFooterConfig,
        marginTextColor: Color,
        paperTextColor: Color,
        emptyPlaceholder: String
    ) -> some View {
        let sorted = widgets.sorted { $0.xRatio < $1.xRatio }
        let snap = ReaderStatusTicker.shared.snapshot
        let ctx = ReaderMarginDisplayContext(
            bookTitle: "长安夜雨",
            chapterTitle: "第十二章 朱雀街的灯笼",
            pageIndex: 2,
            pageCount: 9,
            chapterIndex: 11,
            totalChapters: 324,
            chapterProgressText: "38.4%",
            sessionReadingMinutes: 18,
            remainingChapterMinutes: 5
        )
        if sorted.isEmpty {
            if !emptyPlaceholder.isEmpty {
                Text(emptyPlaceholder)
                    .font(.system(size: 10.5))
                    .foregroundStyle(marginTextColor.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } else {
            HStack(spacing: 8) {
                ForEach(Array(sorted.enumerated()), id: \.element.id) { idx, widget in
                    if idx > 0 {
                        Spacer(minLength: 4)
                    }
                    let label = widget.kind == .battery
                        ? "🔋"
                        : ctx.formattedText(
                            for: widget,
                            timeText: snap.timeText,
                            timeWithSecondsText: snap.timeWithSecondsText,
                            dateText: snap.dateText,
                            weekdayText: snap.weekdayText,
                            batteryPercentText: snap.batteryPercentText,
                            customDateString: { ReaderStatusTicker.formattedCustomDate(pattern: $0) }
                        )
                    let widgetSize = min(13, CGFloat(widget.fontSize ?? hf.fontSize) * 0.88)
                    let widgetAlpha = min(max(widget.opacity ?? hf.opacity, 0.2), 1.0)
                    let textView = Text(label.isEmpty ? widget.kind.displayName : label)
                        .font(.system(size: widgetSize, design: .monospaced))
                        .foregroundStyle(paperTextColor.opacity(widgetAlpha))
                        .lineLimit(1)

                    if hf.chromeStyle == .glassCapsule {
                        textView
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(paperTextColor.opacity(0.08), in: Capsule())
                    } else {
                        textView
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func ttsHighlightPreviewRow(
        text: AttributedString,
        font: Font,
        kerning: CGFloat,
        lineSpace: CGFloat,
        textColor: Color,
        ttsStyle: TTSHighlightStyle,
        ttsColor: Color
    ) -> some View {
        let baseText = Text(text)
            .font(font)
            .kerning(kerning)
            .lineSpacing(lineSpace)
            .foregroundStyle(textColor)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)

        switch ttsStyle {
        case .tintPill:
            baseText
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(ttsColor.opacity(previewIsDark ? 0.22 : 0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .underline:
            VStack(alignment: .leading, spacing: 3) {
                baseText
                Rectangle()
                    .fill(ttsColor.opacity(0.85))
                    .frame(height: 2)
                    .clipShape(Capsule())
            }
        case .leftBar:
            HStack(spacing: 8) {
                Capsule()
                    .fill(ttsColor.opacity(0.9))
                    .frame(width: 3)
                baseText
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Clean Direct-Tap Focus Ring (Zero Wireframe Noise on Inactive Elements)

private extension View {
    func hotspotHighlight(
        active: Bool,
        tag: String,
        accent: Color,
        palette: AppSkinPalette
    ) -> some View {
        self
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        active ? accent.opacity(0.9) : Color.clear,
                        lineWidth: active ? 1.6 : 0
                    )
                    .shadow(color: active ? accent.opacity(0.28) : .clear, radius: active ? 6 : 0)
            )
            .overlay(alignment: .topTrailing) {
                if active {
                    Text(tag)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(accent, in: Capsule())
                        .offset(x: -4, y: -8)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
    }
}
