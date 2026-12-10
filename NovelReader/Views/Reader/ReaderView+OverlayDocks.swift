import SwiftUI

extension ReaderView {

    // MARK: - Ultra-Slim Native iOS 27 Liquid Glass Reader HUD

    func hudOverlay(vm: ReaderViewModel) -> some View {
        let isListeningThisBook = ttsPlayer.isActive && ttsPlayer.activeBook?.id == book.id

        return VStack(spacing: 0) {
            // Top Floating Liquid Glass Islands: Back + Book Capsule | Compact Overflow Menu Orb
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        if !book.isInBookshelf {
                            showPreviewShelfPrompt = true
                        } else {
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            ThemeSlotIconView(slot: .readerBack, size: 15, weight: .semibold)
                                .foregroundStyle(palette.inkPrimary)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(book.title)
                                    .font(.appTitle(size: 14.5, weight: .semibold, palette: palette))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Text(vm.currentChapterTitle)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 16)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")

                    Spacer(minLength: 8)

                    if isAutoPaging {
                        Button {
                            stopAutoPaging()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "pause.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text("自动中")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 13)
                            .frame(minHeight: 44)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }

                    Menu {
                        Button {
                            vm.toggleBookmark()
                            showQuickToast(vm.isCurrentPositionBookmarked ? "已添加书签" : "已移除书签")
                        } label: {
                            ThemeMenuLabel(
                                title: vm.isCurrentPositionBookmarked ? "取消本页书签" : "添加本页书签",
                                slot: .readerBookmark,
                                fallbackSymbol: vm.isCurrentPositionBookmarked ? "bookmark.fill" : "bookmark"
                            )
                        }

                        Button {
                            aiCompanionInitialQuery = ""
                            showHUD = false
                            showAICompanion = true
                        } label: {
                            ThemeMenuLabel(title: "AI 伴读助手", slot: .readerAI)
                        }

                        Button {
                            showSourceSwitch = true
                        } label: {
                            ThemeMenuLabel(title: "切换书源", slot: .readerSourceSwitch)
                        }

                        Button {
                            showHUD = false
                            showInBookSearch = true
                        } label: {
                            ThemeMenuLabel(title: "书内搜索", slot: .readerSearch)
                        }

                        Button {
                            showHUD = false
                            showHighlightRules = true
                        } label: {
                            ThemeMenuLabel(title: "正文高亮规则", slot: .readerHighlight)
                        }

                        if book.sourceType == .localEPUB {
                            Button {
                                let sorted = book.sortedChapters
                                let chapter = sorted.indices.contains(vm.currentChapterIndex) ? sorted[vm.currentChapterIndex] : nil
                                illustrationURLs = chapter.map {
                                    LocalEPUBProvider().illustrationURLs(for: book.id, chapter: $0.meta)
                                } ?? []
                                if !illustrationURLs.isEmpty {
                                    showHUD = false
                                    showIllustrationGallery = true
                                }
                            } label: {
                                Label("本章插图", systemImage: "photo.on.rectangle")
                            }
                        }

                        Divider()

                        Button {
                            if isAutoPaging {
                                stopAutoPaging()
                            } else {
                                showHUD = false
                                startAutoPaging(vm: vm)
                            }
                        } label: {
                            ThemeMenuLabel(
                                title: isAutoPaging ? "停止自动翻页" : "开启自动翻页",
                                slot: .readerAutoPage,
                                fallbackSymbol: isAutoPaging ? "pause.circle" : "play.circle"
                            )
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .accessibilityLabel("更多阅读操作")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissAllReaderOverlays()
                }

            // Slim Floating Liquid Glass Bottom Control Deck
            VStack(spacing: 12) {
                if vm.chapters.count > 1 {
                    HStack(spacing: 10) {
                        Button {
                            Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(vm.currentChapterIndex == 0 ? palette.inkMuted : palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.currentChapterIndex == 0)
                        .accessibilityLabel("上一章")

                        let maxChapterIndex = Double(max(1, vm.chapters.count - 1))
                        Slider(
                            value: Binding(
                                get: {
                                    let raw = draggingChapterIndex ?? Double(vm.currentChapterIndex)
                                    return min(max(0, raw), maxChapterIndex)
                                },
                                set: { draggingChapterIndex = min(max(0, $0), maxChapterIndex) }
                            ),
                            in: 0...maxChapterIndex,
                            step: 1,
                            onEditingChanged: { editing in
                                guard !editing, let pending = draggingChapterIndex else { return }
                                let idx = Int(pending.rounded())
                                draggingChapterIndex = nil
                                if idx != vm.currentChapterIndex {
                                    Task { await vm.loadChapter(at: idx) }
                                }
                            }
                        )
                        .tint(palette.accent)

                        Button {
                            Task { await vm.goToNextChapter() }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(vm.currentChapterIndex + 1 >= vm.chapters.count ? palette.inkMuted : palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.currentChapterIndex + 1 >= vm.chapters.count)
                        .accessibilityLabel("下一章")
                    }

                    Divider().opacity(0.24)
                }

                HStack(spacing: 0) {
                    hudActionButton(title: "目录", slot: .readerTOC) {
                        showTOC = true
                    }
                    hudActionButton(
                        title: "章评",
                        slot: .readerComments,
                        badgeCount: vm.totalChapterCommentCount
                    ) {
                        showHUD = false
                        activeCommentSelection = vm.commentSelection(for: vm.chapterCommentAnchor())
                    }
                    hudActionButton(
                        title: isListeningThisBook ? "听书页" : "听书",
                        slot: .readerTTS,
                        fallbackSymbol: isListeningThisBook ? "waveform" : "headphones",
                        isHighlighted: isListeningThisBook
                    ) {
                        showHUD = false
                        if isListeningThisBook {
                            showAudioPlayer = true
                        } else {
                            startTTSForCurrentChapter(vm: vm)
                            showAudioPlayer = true
                        }
                    }
                    hudSystemActionButton(
                        title: "刷新",
                        systemImage: "arrow.clockwise",
                        isDisabled: vm.isChapterLoadInFlight
                    ) {
                        showHUD = false
                        Task {
                            await vm.refreshCurrentChapter()
                            if vm.errorMessage == nil {
                                showQuickToast("已重新加载本章")
                            }
                        }
                    }
                    hudActionButton(
                        title: settings.effectiveIsDark ? "日间" : "夜间",
                        slot: .readerNight,
                        fallbackSymbol: settings.effectiveIsDark ? "sun.max.fill" : "moon.fill"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            settings.theme = settings.effectiveIsDark ? .paper : .dark
                        }
                        vm.applyTypographyChange()
                    }
                    hudActionButton(
                        title: "设置",
                        slot: .readerTypography,
                        fallbackSymbol: "textformat.size"
                    ) {
                        showHUD = false
                        showSettings = true
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
        }
    }

    func paragraphActionDock(para: SelectedParagraph, vm: ReaderViewModel) -> some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(para.text)
                        .font(.bookSerif(size: 13, weight: .regular))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedParagraph = nil
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 26, height: 26)
                            .background(palette.cardElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().opacity(0.32)

                // 4-Color Quick Highlight Bar + Quote Card Entry
                HStack(spacing: 10) {
                    Text("划线")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)

                    ForEach(HighlightInkColor.allCases) { ink in
                        let isActive = (vm.paragraphHighlights[para.index] == ink.hex)
                        let swatchUIColor = UIColor(hexString: ink.hex) ?? UIColor(palette.accent)
                        let swatch = Color(uiColor: swatchUIColor)
                        let checkInk = AppSkinPalette.palette(for: .pureGlass, colorScheme: swatchUIColor.isPerceivedDark ? .dark : .light).inkPrimary
                        Button {
                            vm.toggleHighlight(paragraphIndex: para.index, paragraphText: para.text, color: ink)
                            showQuickToast(isActive ? "已清除划线" : "已添加「\(ink.displayName)」划线")
                        } label: {
                            Circle()
                                .fill(swatch)
                                .frame(width: 24, height: 24)
                                .overlay {
                                    if isActive {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(checkInk)
                                    }
                                }
                                .overlay(
                                    Circle().strokeBorder(palette.cardBorder, lineWidth: isActive ? 1.5 : 0.6)
                                )
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(ink.displayName)划线")
                    }

                    Spacer()

                    Button {
                        let target = para
                        selectedParagraph = nil
                        quoteCardParagraph = target
                    } label: {
                        Label("金句卡片", systemImage: "rectangle.portrait.on.rectangle.portrait")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    paragraphActionPill(title: "高亮跟读", icon: "waveform", accent: true) {
                        selectedParagraph = nil
                        let startIdx = para.index + (vm.currentChapterTitle.isEmpty ? 0 : 1)
                        startTTSForCurrentChapter(vm: vm, startingAt: startIdx)
                        showQuickToast("已开始本页高亮跟读")
                    }

                    paragraphActionPill(title: "听书面板", icon: "headphones") {
                        selectedParagraph = nil
                        let startIdx = para.index + (vm.currentChapterTitle.isEmpty ? 0 : 1)
                        startTTSForCurrentChapter(vm: vm, startingAt: startIdx)
                        showAudioPlayer = true
                    }

                    paragraphActionPill(title: "写段评", icon: "text.bubble") {
                        selectedParagraph = nil
                        activeCommentSelection = vm.commentSelection(for: vm.paragraphCommentAnchor(for: para.index, paragraphText: para.text))
                    }

                    paragraphActionPill(title: "复制", icon: "doc.on.doc") {
                        UIPasteboard.general.string = para.text
                        selectedParagraph = nil
                        showQuickToast("已复制该段正文")
                    }

                    paragraphActionPill(title: "净化", icon: "wand.and.stars") {
                        vm.addQuickReplaceRule(for: para.text)
                        selectedParagraph = nil
                        showQuickToast("已加入正文净化规则")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    /// Action bar for a double-tapped word/phrase. Reuses the frosted study-card dock style so it
    /// never introduces a new visual language into the reading area.
    func textSelectionDock(selection: SelectedText) -> some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(selection.text)
                        .font(.bookSerif(size: 15, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { selectedText = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 26, height: 26)
                            .background(palette.cardElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().opacity(0.32)

                HStack(spacing: 8) {
                    paragraphActionPill(title: "词典", icon: "book", accent: true) {
                        dictionaryTerm = selection.text
                    }
                    paragraphActionPill(title: "AI 解释", icon: "sparkles") {
                        aiCompanionInitialQuery = ReaderTextSelectionResolver.context(
                            in: selection.pageText, around: selection.range
                        )
                        selectedText = nil
                        showAICompanion = true
                    }
                    paragraphActionPill(title: "写摘录", icon: "square.and.pencil") {
                        quoteCardParagraph = SelectedParagraph(index: -1, text: selection.text)
                        selectedText = nil
                    }
                    paragraphActionPill(title: "复制", icon: "doc.on.doc") {
                        UIPasteboard.general.string = selection.text
                        selectedText = nil
                        showQuickToast("已复制选中文字")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .sheet(item: Binding(
            get: { dictionaryTerm.map { DictionaryTerm(value: $0) } },
            set: { if $0 == nil { dictionaryTerm = nil } }
        )) { term in
            SystemDictionarySheet(term: term.value)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private struct DictionaryTerm: Identifiable {
        let value: String
        var id: String { value }
    }

    private func paragraphActionPill(
        title: String,
        icon: String,
        accent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent ? palette.accent : palette.inkPrimary)
                Text(title)
                    .font(.caption2.weight(accent ? .semibold : .medium))
                    .foregroundStyle(accent ? palette.accent : palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                accent ? palette.accent.opacity(0.11) : palette.cardElevated.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func hudActionButton(
        title: String,
        slot: ThemeIconSlot,
        fallbackSymbol: String? = nil,
        badgeCount: Int = 0,
        isHighlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4.5) {
                ThemeSlotIconView(slot: slot, size: 18, weight: .medium, fallbackSymbol: fallbackSymbol)
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                    .overlay(alignment: .topTrailing) {
                        if badgeCount > 0 {
                            Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(palette.accent, in: Capsule())
                                .offset(x: 11, y: -6)
                        }
                    }
                Text(title)
                    .font(.caption2.weight(isHighlighted ? .semibold : .regular))
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func hudSystemActionButton(
        title: String,
        systemImage: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4.5) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isDisabled ? palette.inkMuted : palette.inkPrimary)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(isDisabled ? palette.inkMuted : palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

/// Thin SwiftUI bridge to Apple's built-in offline dictionary / translation view.
/// `UIReferenceLibraryViewController` is zero-dependency and works without network.
private struct SystemDictionarySheet: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}
