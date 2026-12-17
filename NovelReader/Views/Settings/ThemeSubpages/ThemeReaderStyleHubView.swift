import SwiftUI

/// Dedicated Reader Interface Style Hub: paper texture, live WCAG contrast badge,
/// visual chapter title designer, comment bubble geometry, chapter comment bar, and header/footer.
struct ThemeReaderStyleHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var showTitleDesigner = false
    @State private var notice: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var contrastSummary: (ratio: Double, passesAAA: Bool) {
        let isDark = (colorScheme == .dark)
        let bgHex = isDark ? (activePack.readerPaper.darkBackgroundHex ?? "#121214") : (activePack.readerPaper.lightBackgroundHex ?? "#FFFFFF")
        let fgHex = isDark ? (activePack.readerPaper.darkTextHex ?? "#E5E5EA") : (activePack.readerPaper.lightTextHex ?? "#1D1D1F")
        let bg = UIColor(hexString: bgHex) ?? (isDark ? .black : .white)
        let fg = UIColor(hexString: fgHex) ?? (isDark ? .white : .black)
        let ratio = ThemeContrastAuditor.contrastRatio(foreground: fg, background: bg)
        return (ratio, ratio >= (isDark ? 6.0 : 7.0))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice {
                    Text(notice)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .groupedStudyCard(palette)
                }

                AnyView(readerSpecimenCard)
                AnyView(chapterTitleAndPaperCard)
                AnyView(commentAndChapterBarCard)
                AnyView(headerFooterCard)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("阅读界面")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onDisappear { ThemeSubpagePackMutator.flush(themeManager: themeManager) }
        .sheet(isPresented: $showTitleDesigner) {
            let snapshot = themeManager.compiledSnapshot(for: activePack)
            ChapterTitleVisualDesignerSheet(
                themeName: activePack.name,
                sourcePackID: activePack.id,
                palette: palette,
                previewLightPalette: snapshot.appearance(for: .light).palette,
                previewDarkPalette: snapshot.appearance(for: .dark).palette,
                assetStore: themeManager.assetStore,
                onSavedToLibrary: { themeManager.bumpAssetLibraryRevision() },
                onApply: { compiledCSS, splitNumber in
                    ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                        pack.chapterTitleCSS = compiledCSS
                        pack.chapterTitle.splitChapterNumber = splitNumber
                    }
                    notice = "已更新章节标题样式"
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private var readerSpecimenCard: some View {
        let audit = contrastSummary
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("正文纸面与对比度预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text(String(format: "%.1f:1 %@", audit.ratio, audit.passesAAA ? "达标" : "偏低"))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(audit.passesAAA ? palette.accent : palette.destructiveInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background((audit.passesAAA ? palette.accent : palette.destructiveInk).opacity(0.14), in: Capsule())
            }

            ThemePaperSpecimenView(
                pack: activePack,
                colorScheme: colorScheme,
                assetStore: themeManager.assetStore,
                compact: false
            )
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var chapterTitleAndPaperCard: some View {
        let textureBinding = Binding<ReaderPaperTexture>(
            get: { activePack.readerPaper.texture },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.readerPaper.texture = val
                }
            }
        )
        let intensityBinding = Binding<Double>(
            get: { activePack.readerPaper.textureIntensity },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(
                    themeManager: themeManager,
                    colorScheme: colorScheme,
                    deferDiskWrite: true
                ) { pack in
                    pack.readerPaper.textureIntensity = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 14) {
            Button {
                showTitleDesigner = true
            } label: {
                HStack {
                    Label("打开可视化章节标题设计器", systemImage: "text.aligncenter")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.primaryButtonFg.opacity(0.85))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Divider().opacity(0.28)

            VStack(alignment: .leading, spacing: 8) {
                Text("纸面纹理")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Picker("纸面纹理", selection: textureBinding) {
                    ForEach(ReaderPaperTexture.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            if activePack.readerPaper.texture != .none {
                ThemeSubpageSliderRow(
                    palette: palette,
                    title: "纸纹浓度",
                    valueText: "\(Int((activePack.readerPaper.textureIntensity * 100).rounded()))%",
                    value: intensityBinding,
                    range: 0.10...1.0,
                    onEditingChanged: { editing in
                        if !editing { ThemeSubpagePackMutator.flush(themeManager: themeManager) }
                    }
                )
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var commentAndChapterBarCard: some View {
        let bubbleStyleBinding = Binding<CommentBubbleStyle>(
            get: { activePack.commentStyle.bubbleStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.commentStyle.bubbleStyle = val
                }
            }
        )
        let bubbleScaleBinding = Binding<Double>(
            get: { activePack.commentStyle.bubbleScale },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(
                    themeManager: themeManager,
                    colorScheme: colorScheme,
                    deferDiskWrite: true
                ) { pack in
                    pack.commentStyle.bubbleScale = val
                }
            }
        )
        let chapterBarEnabled = Binding<Bool>(
            get: { activePack.commentStyle.chapterBar.isEnabled },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.commentStyle.chapterBar.isEnabled = val
                }
            }
        )
        let chapterBarOpacity = Binding<Double>(
            get: { activePack.commentStyle.chapterBar.fillOpacity },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(
                    themeManager: themeManager,
                    colorScheme: colorScheme,
                    deferDiskWrite: true
                ) { pack in
                    pack.commentStyle.chapterBar.fillOpacity = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 14) {
            Text("段评气泡与章末热评栏")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("段评气泡样式", selection: bubbleStyleBinding) {
                ForEach(CommentBubbleStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.menu)
            .tint(palette.accent)

            ThemeSubpageSliderRow(
                palette: palette,
                title: "段评气泡缩放",
                valueText: String(format: "%.2f×", activePack.commentStyle.bubbleScale),
                value: bubbleScaleBinding,
                range: 0.5...2.5,
                step: 0.05,
                onEditingChanged: { editing in
                    if !editing { ThemeSubpagePackMutator.flush(themeManager: themeManager) }
                }
            )

            Divider().opacity(0.28)

            Toggle("章末「本章说」液态玻璃热评栏", isOn: chapterBarEnabled)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            if activePack.commentStyle.chapterBar.isEnabled {
                ThemeSubpageSliderRow(
                    palette: palette,
                    title: "热评栏玻璃浓度",
                    valueText: "\(Int((activePack.commentStyle.chapterBar.fillOpacity * 100).rounded()))%",
                    value: chapterBarOpacity,
                    range: 0.15...1.0,
                    onEditingChanged: { editing in
                        if !editing { ThemeSubpagePackMutator.flush(themeManager: themeManager) }
                    }
                )
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var headerFooterCard: some View {
        let chromeBinding = Binding<ReaderHeaderFooterStyle>(
            get: { activePack.headerFooter.chromeStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.headerFooter.chromeStyle = val
                }
            }
        )
        let progressBinding = Binding<ReaderProgressBarStyle>(
            get: { activePack.headerFooter.progressBarStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.headerFooter.progressBarStyle = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("页眉页脚与阅读进度条")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("页眉页脚样式", selection: chromeBinding) {
                ForEach(ReaderHeaderFooterStyle.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .pickerStyle(.segmented)

            Picker("进度条样式", selection: progressBinding) {
                ForEach(ReaderProgressBarStyle.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}
