import SwiftUI

extension ThemeEditorView {

    // MARK: - Live Previews

    var liveReaderPreviewCard: some View {
        let cfg = settings.typographyConfig
        let titleStyle = session.draft.chapterTitle
        let cStyle = session.draft.commentStyle
        let paperBgColor: Color = {
            if let linked = session.draft.readerPaper.resolvedPaperHexPair(isDark: previewIsDark),
               let ui = UIColor(hexString: linked.backgroundHex) {
                return Color(uiColor: ui)
            }
            return previewIsDark ? ReaderTheme.dark.backgroundColor : ReaderTheme.paper.backgroundColor
        }()
        let paperTextColor: Color = {
            if let linked = session.draft.readerPaper.resolvedPaperHexPair(isDark: previewIsDark),
               let ui = UIColor(hexString: linked.textHex) {
                return Color(uiColor: ui)
            }
            return previewIsDark ? ReaderTheme.dark.textColor : ReaderTheme.paper.textColor
        }()
        let defaultAccent = previewPalette.accent
        let titleColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? paperTextColor
        let dialogueColor = session.draft.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let bubbleAlpha = min(max(cStyle.bubbleOpacity, 0.35), 1.0)
        let bubbleText = (cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent)
            .opacity(bubbleAlpha)
        let bubbleFill = (cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? bubbleText.opacity(0.14))
            .opacity(bubbleAlpha)
        let bubbleBorder = (cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? bubbleText.opacity(0.55))
            .opacity(bubbleAlpha)
        let radius = CGFloat(min(max(cStyle.bubbleCornerRadius, 3), 12))
        let resolvedBgFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
        let titleWeight: UIFont.Weight = titleStyle.isBold ? .semibold : .regular
        let titleFontSize = min(22, 14 + CGFloat(titleStyle.sizeDelta))
        let titleUIFont = titleStyle.fontFamily?.uiFont(size: titleFontSize, weight: titleWeight)
            ?? cfg.resolvedUIFont(size: titleFontSize, weight: titleWeight)
        let splitHeading = titleStyle.splitChapterNumber
            ? ChapterTitleThemeConfig.splitHeading("第一章 朱雀街的灯笼")
            : (kicker: nil as String?, mainTitle: "第一章 朱雀街的灯笼")
        let hf = session.draft.headerFooter
        let marginTextColor = paperTextColor.opacity(min(max(hf.opacity, 0.2), 0.95))
        let bubbleLabel = cStyle.bubbleShowIcon ? "✦28" : "28"
        let bubbleFontSize = max(9.5, 14.5 * CGFloat(min(max(cStyle.bubbleFontScale, 0.58), 0.92)))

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
                // Live Header Margin Preview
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

                // Title preview
                VStack(alignment: titleStyle.alignment == .center ? .center : .leading, spacing: 4) {
                    if let kicker = splitHeading.kicker {
                        Text(kicker)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(titleColor.opacity(0.66))
                    }
                    HStack(spacing: 5) {
                        if titleStyle.decoration == .cinnabarStamp {
                            RoundedRectangle(cornerRadius: 2).fill(defaultAccent).frame(width: 3.5, height: 17)
                        }
                        Text(splitHeading.mainTitle)
                            .font(Font(titleUIFont))
                            .foregroundStyle(titleColor)
                    }
                    if titleStyle.decoration == .thinLine {
                        Rectangle().fill(defaultAccent.opacity(0.55)).frame(width: 90, height: 1.2)
                    } else if titleStyle.decoration == .doubleBookLine {
                        VStack(spacing: 2.5) {
                            Rectangle().fill(defaultAccent.opacity(0.55)).frame(height: 1.1)
                            Rectangle().fill(defaultAccent.opacity(0.28)).frame(height: 0.6)
                        }
                    } else if titleStyle.decoration == .diamondOrnament {
                        HStack(spacing: 6) {
                            Rectangle().fill(defaultAccent.opacity(0.45)).frame(width: 34, height: 0.8)
                            Rectangle().fill(defaultAccent.opacity(0.8)).frame(width: 4.5, height: 4.5).rotationEffect(.degrees(45))
                            Rectangle().fill(defaultAccent.opacity(0.45)).frame(width: 34, height: 0.8)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: titleStyle.alignment == .center ? .center : .leading)
                .padding(.horizontal, titleStyle.decoration == .bannerTint ? 8 : 0)
                .padding(.vertical, titleStyle.decoration == .bannerTint ? 5 : 0)
                .background(
                    titleStyle.decoration == .bannerTint ? defaultAccent.opacity(previewIsDark ? 0.18 : 0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )

                // Prose + live comment bubble
                HStack(alignment: .bottom, spacing: 6) {
                    Text(previewBody)
                        .font(Font(cfg.resolvedUIFont(size: 14, weight: .regular)))
                        .foregroundStyle(paperTextColor)
                        .lineLimit(2)

                    Group {
                        switch cStyle.bubbleStyle {
                        case .brackets:
                            Text("〔\(bubbleLabel)〕")
                                .font(.system(size: bubbleFontSize, weight: .semibold, design: .monospaced))
                                .foregroundStyle(bubbleText)
                        case .capsule:
                            Text(bubbleLabel)
                                .font(.system(size: bubbleFontSize, weight: .semibold, design: .monospaced))
                                .foregroundStyle(bubbleText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(bubbleFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(bubbleBorder, lineWidth: 0.8))
                        case .stamp:
                            Text(bubbleLabel)
                                .font(.system(size: bubbleFontSize, weight: .bold, design: .monospaced))
                                .foregroundStyle(bubbleText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(bubbleFill.opacity(0.4), in: RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous).strokeBorder(bubbleBorder, lineWidth: 1.1))
                        case .minimal:
                            Text(bubbleLabel)
                                .font(.system(size: bubbleFontSize, weight: .medium, design: .monospaced))
                                .foregroundStyle(bubbleText)
                        }
                    }
                }

                // Live god comment card
                HStack(spacing: 6) {
                    if cStyle.godCommentStyle == .accentBar {
                        RoundedRectangle(cornerRadius: 1.5).fill(bubbleText).frame(width: 2.5, height: 18)
                    }
                    Text("神评")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(bubbleText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(bubbleText.opacity(0.12), in: Capsule())
                    Text("长安夜雨配半枚铜鱼符，氛围感直接拉满！")
                        .font(.caption2)
                        .foregroundStyle(paperTextColor.opacity(0.75))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, cStyle.godCommentStyle == .accentBar ? 4 : 8)
                .padding(.vertical, cStyle.godCommentStyle == .accentBar ? 2 : 6)
                .background {
                    switch cStyle.godCommentStyle {
                    case .accentBar:
                        Color.clear
                    case .tintedCard:
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bubbleText.opacity(0.09))
                    case .classicBox:
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(bubbleText.opacity(0.04))
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(bubbleText.opacity(0.32), lineWidth: 0.8))
                    }
                }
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
        .frame(height: 172)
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
