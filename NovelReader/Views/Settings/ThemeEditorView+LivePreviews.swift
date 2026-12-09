import SwiftUI

extension ThemeEditorView {

    // MARK: - Live Previews

    var liveReaderPreviewCard: some View {
        let cfg = settings.typographyConfig
        let titleStyle = session.draft.chapterTitle
        let css = session.draft.resolvedReaderCSS(isDark: previewIsDark)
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
        let dialogueColor = session.draft.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let resolvedBgFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
        let hf = session.draft.headerFooter
        let marginTextColor = paperTextColor.opacity(min(max(hf.opacity, 0.2), 0.95))
        let baseUIFont = cfg.resolvedUIFont(size: 14, weight: .regular)

        let previewBody: AttributedString = {
            let raw = (titleStyle.dropCapEnabled ? "" : "　　") + "立秋后的长安城，“灯笼亮了。”暮色更早些。"
            var attr = AttributedString(raw)
            if let dialogueColor {
                for r in TextPaginator.dialogueRanges(in: raw) {
                    if let s = AttributedString.Index(r.lowerBound, within: attr),
                       let e = AttributedString.Index(r.upperBound, within: attr) {
                        attr[s..<e].foregroundColor = dialogueColor
                    }
                }
            }
            if titleStyle.dropCapEnabled, let second = raw.index(raw.startIndex, offsetBy: 1, limitedBy: raw.endIndex),
               let s = AttributedString.Index(raw.startIndex, within: attr),
               let e = AttributedString.Index(second, within: attr) {
                attr[s..<e].font = Font(titleStyle.fontFamily?.uiFont(size: 21, weight: .bold) ?? cfg.resolvedUIFont(size: 21, weight: .bold))
                attr[s..<e].foregroundColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent
            }
            return attr
        }()

        return ZStack {
            paperBgColor
            if let img = themeManager.assetStore.blurredImage(named: resolvedBgFilename, radius: session.draft.readerPaper.backgroundBlur) {
                GeometryReader { geo in
                    if session.draft.readerPaper.backgroundTileMode {
                        Image(uiImage: img)
                            .resizable(resizingMode: .tile)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                }
                paperBgColor.opacity(min(max(session.draft.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
            }
            if session.draft.readerPaper.texture != .none {
                ProceduralPaperTextureView(
                    texture: session.draft.readerPaper.texture,
                    intensity: session.draft.readerPaper.textureIntensity,
                    isDark: previewIsDark
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                if hf.headerLeft != .none || hf.headerCenter != .none || hf.headerRight != .none {
                    VStack(spacing: 3) {
                        HStack {
                            Text(previewMarginText(for: hf.headerLeft))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(previewMarginText(for: hf.headerCenter))
                                .frame(maxWidth: .infinity, alignment: .center)
                            Text(previewMarginText(for: hf.headerRight))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.system(size: min(11, CGFloat(hf.fontSize) * 0.85), design: .monospaced))
                        .foregroundStyle(marginTextColor)
                        .lineLimit(1)

                        if hf.showHeaderDivider {
                            Rectangle().fill(marginTextColor.opacity(0.32)).frame(height: 0.6)
                        }
                    }
                }

                // Live CSS + SVG Chapter Title Preview
                ReaderCSSChapterTitleView(
                    rawTitle: "第一章 朱雀街的灯笼",
                    splitChapterNumber: titleStyle.splitChapterNumber,
                    titleBlock: css.chapterTitle,
                    kickerBlock: css.chapterKicker,
                    baseFont: baseUIFont,
                    fallbackTitleSize: 18,
                    accent: accentUI,
                    ink: paperTextUI,
                    secondaryInk: secondaryInkUI,
                    paper: paperBgUI,
                    compact: false
                )

                // Live Prose + CSS/SVG Comment Bubble Preview
                HStack(alignment: .center, spacing: 6) {
                    Text(previewBody)
                        .font(Font(baseUIFont))
                        .foregroundStyle(paperTextColor)
                        .lineLimit(1)

                    ReaderCSSCommentBubbleView(
                        count: 28,
                        block: css.commentBubble,
                        baseFont: baseUIFont,
                        accent: accentUI,
                        ink: paperTextUI,
                        secondaryInk: secondaryInkUI,
                        paper: paperBgUI
                    )
                }

                // Live CSS/SVG God Comment Card Preview
                ReaderCSSGodCommentCardView(
                    text: "长安夜雨配半枚铜鱼符，氛围感直接拉满！",
                    containerBlock: css.godComment,
                    tagBlock: css.godCommentTag,
                    textBlock: css.godCommentText,
                    baseFont: baseUIFont,
                    accent: accentUI,
                    ink: paperTextUI,
                    secondaryInk: secondaryInkUI,
                    paper: paperBgUI,
                    compact: true
                )

                // Live Footer Margin + Progress Bar Preview
                VStack(spacing: 4) {
                    if hf.footerLeft != .none || hf.footerCenter != .none || hf.footerRight != .none {
                        HStack {
                            Text(previewMarginText(for: hf.footerLeft))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(previewMarginText(for: hf.footerCenter))
                                .frame(maxWidth: .infinity, alignment: .center)
                            Text(previewMarginText(for: hf.footerRight))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.system(size: min(10.5, CGFloat(hf.fontSize) * 0.85), design: .monospaced))
                        .foregroundStyle(marginTextColor)
                        .lineLimit(1)
                    }

                    if hf.progressBarStyle != .hidden {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(paperTextColor.opacity(0.14))
                                Capsule()
                                    .fill(defaultAccent.opacity(0.8))
                                    .frame(width: geo.size.width * 0.38)
                            }
                        }
                        .frame(height: hf.progressBarStyle == .chapterTicks ? 3 : 1.5)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(minHeight: 186)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(previewPalette.cardBorder, lineWidth: 0.9)
        )
    }

    var liveChromePreviewCard: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: previewPalette)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(session.draft.name.isEmpty ? "观页" : session.draft.name)
                        .font(.appTitle(size: 19, weight: .bold, palette: previewPalette))
                        .foregroundStyle(previewPalette.inkPrimary)
                        .lineLimit(1)

                    Spacer()

                    HStack(spacing: 8) {
                        ThemeSlotIconView(slot: .bookshelfStats, size: 12, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .bookshelfImport, size: 12, explicitPack: session.draft)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(previewPalette.inkPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .liquidGlassSurface(previewPalette, in: Capsule(), interactive: false)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(session.draft.chrome.glassStyle.displayName) · 圆角 \(themeSafeInt(session.draft.chrome.cardCornerRadius))pt")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(previewPalette.inkPrimary)
                        Text("密度 \(session.draft.chrome.listDensity.displayName) · 图标 \(session.draft.iconOverrides.count)/\(ThemeIconSlot.allCases.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(previewPalette.inkMuted)
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        ThemeSlotIconView(slot: .tabBookshelf, size: 14, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .tabDiscover, size: 14, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .tabSettings, size: 14, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .tabSearch, size: 14, explicitPack: session.draft)
                    }
                    .foregroundStyle(previewPalette.accent)
                }
                .padding(12)
                .studyCard(previewPalette)
            }
            .padding(14)
        }
        .frame(height: 152)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(previewPalette.cardBorder, lineWidth: 0.9)
        )
    }

    private func previewMarginText(for slot: ReaderMarginSlot) -> String {
        switch slot {
        case .none: return ""
        case .bookTitle: return "长安夜雨"
        case .chapterTitle: return "第一章 朱雀街"
        case .progressPercent: return "36.2%"
        case .pageNumber: return "3 / 12"
        case .time: return "21:30"
        case .battery: return "88%"
        case .timeAndBattery: return "21:30 · 88%"
        }
    }
}
