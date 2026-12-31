import SwiftData
import SwiftUI

enum ReaderWorkshopAction: Sendable {
    case immersionTools
    case rsvpSpeedReader
    case worldbuildingCodex
    case storyPacingRadar
    case chapterDiff
    case physicalBookBridge
    case focusRitual
    case spacedRepetition
    case panicScreen
}

extension ReaderView {

    // MARK: - Ultra-Slim Native iOS 27 Liquid Glass Reader HUD

    private func resolvedLegadoProvider(vm: ReaderViewModel) -> LegadoProvider? {
        guard book.sourceType.isLegadoBacked else { return nil }
        let sourceURL = book.sourceIdentifier
        guard !sourceURL.isEmpty else { return nil }
        let cacheKey = "\(sourceURL)#\(vm.sourceGeneration)"
        if let hit = Self.hudLegadoProviderCache[cacheKey] {
            return hit
        }
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        let provider = (try? modelContext.fetch(query).first)?.parsedSource.map { LegadoProvider(source: $0) }
        if Self.hudLegadoProviderCache.count > 12 {
            Self.hudLegadoProviderCache.removeAll(keepingCapacity: true)
        }
        Self.hudLegadoProviderCache[cacheKey] = provider
        return provider
    }

    @MainActor
    private static var hudLegadoProviderCache: [String: LegadoProvider?] = [:]

    private func currentChapterMeta(vm: ReaderViewModel) -> ChapterMeta? {
        guard vm.chapters.indices.contains(vm.currentChapterIndex) else { return nil }
        return vm.chapters[vm.currentChapterIndex].meta
    }

    func hudOverlay(vm: ReaderViewModel, isVisible: Bool = true) -> some View {
        let legadoProvider = resolvedLegadoProvider(vm: vm)
        return ReaderHUDOverlayView(
            isVisible: isVisible,
            book: book,
            vm: vm,
            palette: palette,
            isListeningThisBook: ttsPlayer.isActive && ttsPlayer.activeBook?.id == book.id,
            isAutoPaging: isAutoPaging || teleprompter.isActive,
            isDarkPaper: settings.effectiveIsDark,
            draggingChapterIndex: $draggingChapterIndex,
            onBack: {
                if !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    closeReader()
                }
            },
            onStopAutoPaging: {
                stopAutoPaging()
                teleprompter.stop()
            },
            onToggleBookmark: {
                vm.toggleBookmark()
                showQuickToast(vm.isCurrentPositionBookmarked ? "已添加书签" : "已移除书签")
            },
            onOpenAICompanion: {
                showHUD = false
                sheetRouter.present(.aiCompanion(initialQuery: ""))
            },
            onOpenVocabulary: {
                showHUD = false
                sheetRouter.present(.vocabulary(term: "", context: ""))
            },
            onOpenForeshadowing: {
                showHUD = false
                sheetRouter.present(.foreshadowing(seedExcerpt: ""))
            },
            canToggleSplitCompanion: true,
            isSplitCompanionOpen: showSplitCompanionSidebar,
            onToggleSplitCompanion: {
                withAnimation(AppMotion.snappy) {
                    showSplitCompanionSidebar.toggle()
                    if horizontalSizeClass == .regular {
                        settings.readerCompanionSidebarRememberOpen = showSplitCompanionSidebar
                    }
                }
            },
            onOpenSourceSwitch: { sheetRouter.present(.sourceSwitch(autoSwitchBest: false)) },
            onOpenInBookSearch: {
                showHUD = false
                sheetRouter.present(.inBookSearch)
            },
            onOpenHighlightRules: {
                showHUD = false
                sheetRouter.present(.highlightRules)
            },
            onOpenContextualTypesetting: {
                showHUD = false
                sheetRouter.present(.contextualTypesetting)
            },
            onWorkshopAction: { action in
                showHUD = false
                switch action {
                case .immersionTools: sheetRouter.present(.immersionTools)
                case .rsvpSpeedReader: sheetRouter.present(.rsvpSpeedReader)
                case .worldbuildingCodex: sheetRouter.present(.worldbuildingCodex)
                case .storyPacingRadar: sheetRouter.present(.storyPacingRadar)
                case .chapterDiff: sheetRouter.present(.chapterDiff)
                case .physicalBookBridge: sheetRouter.present(.physicalBookBridge)
                case .focusRitual: sheetRouter.present(.focusRitualSetup)
                case .spacedRepetition: sheetRouter.present(.spacedRepetition)
                case .panicScreen:
                    withAnimation(.easeInOut(duration: 0.16)) {
                        PanicScreenStore.shared.isActive = true
                    }
                }
            },
            onOpenEPUBIllustrations: {
                let sorted = book.sortedChapters
                let chapter = sorted.indices.contains(vm.currentChapterIndex) ? sorted[vm.currentChapterIndex] : nil
                let urls = chapter.map {
                    LocalEPUBProvider().illustrationURLs(for: book.id, chapter: $0.meta)
                } ?? []
                if !urls.isEmpty {
                    showHUD = false
                    sheetRouter.present(.illustrationGallery(urls))
                }
            },
            onTriggerSourceCustomButton: (legadoProvider?.supportsCustomButtonAction == true) ? {
                guard let provider = legadoProvider else { return }
                let descriptor = BookDescriptor(book: book)
                let chapter = currentChapterMeta(vm: vm)
                showHUD = false
                Task {
                    do {
                        _ = try await provider.runContentCallback(
                            event: "clickCustomButton",
                            book: descriptor,
                            chapter: chapter
                        )
                    } catch {
                        showQuickToast("源站扩展执行失败：\(error.localizedDescription)")
                    }
                }
            } : nil,
            onTriggerSourceAuthor: (legadoProvider?.supportsAuthorCallback == true) ? {
                guard let provider = legadoProvider else { return }
                let descriptor = BookDescriptor(book: book)
                let chapter = currentChapterMeta(vm: vm)
                showHUD = false
                Task {
                    do {
                        _ = try await provider.runContentCallback(
                            event: "clickAuthor",
                            book: descriptor,
                            chapter: chapter
                        )
                    } catch {
                        showQuickToast("打开作者主页失败：\(error.localizedDescription)")
                    }
                }
            } : nil,
            onTriggerSourcePayAction: (legadoProvider?.supportsPayAction == true) ? {
                guard let provider = legadoProvider, let chapter = currentChapterMeta(vm: vm) else { return }
                let descriptor = BookDescriptor(book: book)
                showHUD = false
                Task {
                    do {
                        let unlocked = try await provider.runPayAction(book: descriptor, chapter: chapter)
                        if unlocked {
                            await vm.refreshCurrentChapter()
                            showQuickToast("已解锁并刷新本章")
                        }
                    } catch {
                        showQuickToast("解锁本章失败：\(error.localizedDescription)")
                    }
                }
            } : nil,
            onToggleAutoPage: {
                if settings.effectivePageTurnMode(for: book.id) == .vertical {
                    if teleprompter.isActive {
                        teleprompter.stop()
                    } else {
                        showHUD = false
                        teleprompter.start()
                    }
                } else if isAutoPaging {
                    stopAutoPaging()
                } else {
                    showHUD = false
                    startAutoPaging(vm: vm)
                }
            },
            onDismissOverlays: { dismissAllReaderOverlays() },
            onOpenTOC: {
                if horizontalSizeClass == .regular {
                    withAnimation(AppMotion.snappy) {
                        showHUD = false
                        showSidebarTOC.toggle()
                    }
                } else {
                    sheetRouter.present(.toc)
                }
            },
            onOpenComments: {
                showHUD = false
                sheetRouter.present(.comments(vm.commentSelection(for: vm.chapterCommentAnchor())))
            },
            onOpenTTS: {
                let listening = ttsPlayer.isActive && ttsPlayer.activeBook?.id == book.id
                showHUD = false
                if listening {
                    showAudioPlayer = true
                } else {
                    startTTSForCurrentChapter(vm: vm)
                    showAudioPlayer = true
                }
            },
            onRefreshChapter: {
                showHUD = false
                Task {
                    await vm.refreshCurrentChapter()
                    if vm.errorMessage == nil {
                        showQuickToast("已重新加载本章")
                    }
                }
            },
            onToggleNight: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    settings.theme = settings.effectiveIsDark ? .paper : .dark
                }
                vm.applyTypographyChange()
            },
            onOpenSettings: {
                if horizontalSizeClass == .regular {
                    showSettingsPopover = true
                } else {
                    showHUD = false
                    sheetRouter.present(.settings)
                }
            },
            onQuickAction: { action in
                executeQuickAction(action, vm: vm)
            }
        )
    }

    func executeQuickAction(_ action: ReaderQuickActionID, vm: ReaderViewModel) {
        showHUD = false
        switch action {
        case .panicScreen:
            withAnimation(.easeInOut(duration: 0.14)) {
                PanicScreenStore.shared.isActive.toggle()
            }
        case .readingRuler:
            ReadingEnhancementStore.shared.readingRulerEnabled.toggle()
            showQuickToast(ReadingEnhancementStore.shared.readingRulerEnabled ? "已开启阅读标尺" : "已关闭阅读标尺")
        case .rsvpSpeedReader:
            sheetRouter.present(.rsvpSpeedReader)
        case .worldbuildingCodex:
            sheetRouter.present(.worldbuildingCodex)
        case .storyPacingRadar:
            sheetRouter.present(.storyPacingRadar)
        case .chapterDiff:
            sheetRouter.present(.chapterDiff)
        case .focusRitual:
            sheetRouter.present(.focusRitualSetup)
        case .physicalBookOCR:
            sheetRouter.present(.physicalBookBridge)
        case .spacedRepetition:
            sheetRouter.present(.spacedRepetition)
        case .inlineBilingual:
            let nextMode = ChapterBilingualStore.shared.cycleMode()
            showQuickToast("双语模式：\(nextMode.displayName)")
            if nextMode != .off, !vm.currentChapterText.isEmpty {
                ChapterBilingualStore.shared.ensureTranslations(for: book.id, chapterText: vm.currentChapterText) {
                    vm.applyTypographyChange()
                }
            }
            vm.applyTypographyChange()
        case .aiCompanion:
            sheetRouter.present(.aiCompanion(initialQuery: ""))
        case .ttsAudio:
            let listening = ttsPlayer.isActive && ttsPlayer.activeBook?.id == book.id
            if !listening {
                startTTSForCurrentChapter(vm: vm)
            }
            showAudioPlayer = true
        case .characterGraph:
            sheetRouter.present(.characterGraph)
        case .highlightRules:
            sheetRouter.present(.highlightRules)
        case .nightMode:
            withAnimation(.easeInOut(duration: 0.2)) {
                settings.theme = settings.effectiveIsDark ? .paper : .dark
            }
            vm.applyTypographyChange()
        }
    }

    func handleCustomGesture(_ gesture: ReaderCustomGesture, vm: ReaderViewModel) {
        if gesture == .shakeDevice, ttsPlayer.isActive, case .countdown(let remaining) = ttsPlayer.sleepTimerMode, remaining > 0 {
            let extraMins = TTSSleepFadeStore.shared.shakeToExtendMinutes
            let totalMins = max(1, Int(ceil(Double(remaining) / 60.0))) + extraMins
            ttsPlayer.setSleepTimer(minutes: totalMins)
            showQuickToast("已延续听书定时 +\(extraMins) 分钟")
            return
        }
        guard let action = ReaderQuickActionStore.shared.action(for: gesture) else { return }
        executeQuickAction(action, vm: vm)
    }

    func paragraphActionDock(para: SelectedParagraph, vm: ReaderViewModel) -> some View {
        ReaderParagraphActionDockView(
            bookID: book.id,
            currentChapterIndex: vm.currentChapterIndex,
            excerpt: para.text,
            activeHighlightHex: vm.paragraphHighlights[para.index],
            palette: palette,
            onDismiss: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    selectedParagraph = nil
                }
            },
            onToggleHighlight: { ink in
                let isActive = (vm.paragraphHighlights[para.index] == ink.hex)
                vm.toggleHighlight(paragraphIndex: para.index, paragraphText: para.text, color: ink)
                showQuickToast(isActive ? "已清除划线" : "已添加「\(ink.displayName)」划线")
            },
            onQuoteCard: {
                let target = para
                selectedParagraph = nil
                sheetRouter.present(.quoteCard(target))
            },
            onFollowRead: {
                selectedParagraph = nil
                let startIdx = para.index + (vm.currentChapterTitle.isEmpty ? 0 : 1)
                startTTSForCurrentChapter(vm: vm, startingAt: startIdx)
                showQuickToast("已开始本页高亮跟读")
            },
            onAudioPanel: {
                selectedParagraph = nil
                let startIdx = para.index + (vm.currentChapterTitle.isEmpty ? 0 : 1)
                startTTSForCurrentChapter(vm: vm, startingAt: startIdx)
                showAudioPlayer = true
            },
            onComment: {
                selectedParagraph = nil
                sheetRouter.present(.comments(vm.commentSelection(for: vm.paragraphCommentAnchor(for: para.index, paragraphText: para.text))))
            },
            onCopy: {
                UIPasteboard.general.string = para.text
                selectedParagraph = nil
                showQuickToast("已复制该段正文")
            },
            onCharacterLookup: {
                openCharacterQuickLookup(for: para.text, vm: vm)
            },
            onInspectEntityTerm: { term in
                openCharacterQuickLookup(for: term, vm: vm)
            },
            onForeshadowing: {
                let excerpt = para.text
                selectedParagraph = nil
                sheetRouter.present(.foreshadowing(seedExcerpt: excerpt))
            },
            onTranslate: {
                let target = para.text
                selectedParagraph = nil
                inlineTranslationText = target
            },
            onAddToStudyNote: {
                let excerpt = para.text
                selectedParagraph = nil
                ChapterStudyNotesStore.shared.appendQuotedExcerpt(
                    excerpt,
                    for: book.id,
                    chapterIndex: vm.currentChapterIndex,
                    chapterTitle: vm.currentChapterTitle
                )
                withAnimation(AppMotion.snappy) {
                    showSplitCompanionSidebar = true
                    if horizontalSizeClass == .regular {
                        settings.readerCompanionSidebarRememberOpen = true
                    }
                }
                showQuickToast("已插入伴读研读笔记")
            },
            onPurify: {
                vm.addQuickReplaceRule(for: para.text)
                selectedParagraph = nil
                showQuickToast("已加入正文净化规则")
            }
        )
    }

    /// Action bar for a double-tapped word/phrase. Reuses the frosted study-card dock style so it
    /// never introduces a new visual language into the reading area.
    func openCharacterQuickLookup(for text: String, vm: ReaderViewModel) {
        let allEntries = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: vm.currentChapterIndex,
            in: modelContext
        )
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = allEntries.filter { entry in
            if trimmed.contains(entry.name) || entry.name.contains(trimmed) { return true }
            return entry.aliasList.contains { alias in
                alias.count >= 2 && (trimmed.contains(alias) || alias.contains(trimmed))
            }
        }
        let fallback: String? = (trimmed.count <= 14 && !trimmed.isEmpty) ? trimmed : nil
        let matchedLore = WorldbuildingCodexStore.shared.matchingEntries(
            in: trimmed,
            bookID: book.id,
            throughChapterIndex: vm.currentChapterIndex
        )
        let shouldShowEmptyEntriesForLoreHit = matched.isEmpty && !matchedLore.isEmpty
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            showHUD = false
            sheetRouter.dismissSettingsIfNeeded()
            selectedParagraph = nil
            selectedText = nil
            characterLookupRequest = CharacterLookupRequest(
                entries: shouldShowEmptyEntriesForLoreHit ? [] : (matched.isEmpty ? Array(allEntries.prefix(6)) : matched),
                fallbackQuery: fallback
            )
        }
    }

    func textSelectionDock(selection: SelectedText, vm: ReaderViewModel) -> some View {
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
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭选词菜单")
                }

                Divider().opacity(0.32)

                ReaderSelectionOfflineArchiveBanner(
                    bookID: book.id,
                    currentChapterIndex: vm.currentChapterIndex,
                    selectedText: selection.text,
                    palette: palette,
                    onTapOpenFullLookup: {
                        openCharacterQuickLookup(for: selection.text, vm: vm)
                    }
                )

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        paragraphActionPill(title: "AI 伴读", icon: "sparkles", accent: true) {
                            let target = selection
                            withAnimation(.easeInOut(duration: 0.18)) {
                                selectedText = nil
                                inlineAIQuery = target
                            }
                        }
                        paragraphActionPill(title: "纠错", icon: "wand.and.stars") {
                            let target = selection.text
                            selectedText = nil
                            sheetRouter.present(.inlineCorrection(target))
                        }
                        paragraphActionPill(title: "人物", icon: "person.text.rectangle") {
                            openCharacterQuickLookup(for: selection.text, vm: vm)
                        }
                        paragraphActionPill(title: "记伏笔", icon: "sparkle.magnifyingglass") {
                            let excerpt = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !excerpt.isEmpty {
                                ForeshadowingStore.shared.addClue(
                                    bookID: book.id,
                                    bookTitle: book.title,
                                    chapterIndex: vm.currentChapterIndex,
                                    chapterTitle: vm.currentChapterTitle,
                                    excerpt: excerpt,
                                    note: String(excerpt.prefix(80)),
                                    category: .foreshadowing
                                )
                                showQuickToast("已记入本书伏笔线索")
                            }
                            selectedText = nil
                        }
                        paragraphActionPill(title: "加高亮", icon: "capsule.inset.filled") {
                            let term = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !term.isEmpty {
                                let rule = HighlightRule(
                                    name: "高亮 · \(String(term.prefix(10)))",
                                    pattern: term,
                                    isRegex: false,
                                    colorHex: HighlightInkColor.indigo.hex,
                                    style: .liquidGlassPill,
                                    isEnabled: true,
                                    scope: book.title
                                )
                                HighlightRuleStore.shared.add(rule)
                                vm.applyTypographyChange()
                                showQuickToast("已将「\(term)」加入本书高亮")
                            }
                            selectedText = nil
                        }
                        paragraphActionPill(title: "词典", icon: "book.closed") {
                            dictionaryTerm = selection.text
                        }
                        paragraphActionPill(title: "译文", icon: "translate") {
                            let target = selection.text
                            selectedText = nil
                            inlineTranslationText = target
                        }
                        paragraphActionPill(title: "生词", icon: "character.book.closed") {
                            let term = selection.text
                            let ctx = ReaderTextSelectionResolver.context(
                                in: selection.pageText, around: selection.range
                            )
                            selectedText = nil
                            sheetRouter.present(.vocabulary(term: term, context: ctx))
                        }
                        paragraphActionPill(title: "溯源", icon: "clock.arrow.circlepath") {
                            let term = selection.text
                            selectedText = nil
                            sheetRouter.present(.spoilerFreeRecall(term))
                        }
                        paragraphActionPill(title: "复制", icon: "doc.on.doc") {
                            UIPasteboard.general.string = selection.text
                            selectedText = nil
                            showQuickToast("已复制选中文字")
                        }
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
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 56)
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .background(
                accent ? palette.accent.opacity(0.11) : palette.cardElevated.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Compact bookshelf-long-press-style paragraph action sheet with a clean 2×4 circular orb grid
/// and an optional expandable "更多" strip so zero labels truncate or overlap.
private struct ReaderParagraphActionDockView: View {
    let bookID: UUID
    let currentChapterIndex: Int
    let excerpt: String
    let activeHighlightHex: String?
    let palette: AppSkinPalette
    let onDismiss: () -> Void
    let onToggleHighlight: (HighlightInkColor) -> Void
    let onQuoteCard: () -> Void
    let onFollowRead: () -> Void
    let onAudioPanel: () -> Void
    let onComment: () -> Void
    let onCopy: () -> Void
    let onCharacterLookup: () -> Void
    let onInspectEntityTerm: (String) -> Void
    let onForeshadowing: () -> Void
    let onTranslate: () -> Void
    let onAddToStudyNote: () -> Void
    let onPurify: () -> Void

    @State private var showMoreTools = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                // 1. Excerpt preview header
                HStack(spacing: 10) {
                    Text(excerpt)
                        .font(.bookSerif(size: 13.5, weight: .regular))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 30, height: 30)
                            .background(palette.cardElevated, in: Circle())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭段落工具栏")
                }

                ReaderParagraphEntityChipsStrip(
                    bookID: bookID,
                    currentChapterIndex: currentChapterIndex,
                    paragraphText: excerpt,
                    palette: palette,
                    onTapEntity: onInspectEntityTerm
                )

                // 2. Highlight swatches + Quote Card capsule strip
                HStack(spacing: 2) {
                    Text("划线")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.trailing, 2)

                    ForEach(HighlightInkColor.allCases) { ink in
                        let isActive = (activeHighlightHex == ink.hex)
                        let swatchUIColor = UIColor(hexString: ink.hex) ?? UIColor(palette.accent)
                        let swatch = Color(uiColor: swatchUIColor)
                        let checkInk = AppSkinPalette.palette(for: .pureGlass, colorScheme: swatchUIColor.isPerceivedDark ? .dark : .light).inkPrimary
                        Button {
                            onToggleHighlight(ink)
                        } label: {
                            Circle()
                                .fill(swatch)
                                .frame(width: 22, height: 22)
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
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(ink.displayName)划线")
                    }

                    Spacer(minLength: 2)

                    Button(action: onQuoteCard) {
                        Label("金句卡", systemImage: "rectangle.portrait.on.rectangle.portrait")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 34)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(palette.cardElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 3. Clean 2×4 circular orb grid (matches BookLongPressActionSheet visual language)
                LazyVGrid(columns: columns, spacing: 12) {
                    orbButton(title: "跟读", icon: "waveform", highlighted: true, action: onFollowRead)
                    orbButton(title: "听书", icon: "headphones", action: onAudioPanel)
                    orbButton(title: "段评", icon: "text.bubble", action: onComment)
                    orbButton(title: "复制", icon: "doc.on.doc", action: onCopy)

                    orbButton(title: "人物", icon: "person.text.rectangle", action: onCharacterLookup)
                    orbButton(title: "伏笔", icon: "sparkle.magnifyingglass", action: onForeshadowing)
                    orbButton(title: "译文", icon: "translate", action: onTranslate)
                    orbButton(
                        title: showMoreTools ? "收起" : "更多",
                        icon: showMoreTools ? "chevron.up" : "ellipsis",
                        highlighted: showMoreTools
                    ) {
                        withAnimation(AppMotion.snappy) {
                            showMoreTools.toggle()
                        }
                    }
                }

                // 4. Optional L2 inline row for secondary tools (no clutter by default)
                if showMoreTools {
                    HStack(spacing: 10) {
                        secondaryCapsule(title: "记入研读", icon: "note.text.badge.plus", action: onAddToStudyNote)
                        secondaryCapsule(title: "净化规则", icon: "wand.and.stars", action: onPurify)
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    private func orbButton(
        title: String,
        icon: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(highlighted ? palette.accent.opacity(0.16) : palette.cardElevated.opacity(0.85))
                        .frame(width: 44, height: 44)
                    Circle()
                        .strokeBorder(highlighted ? palette.accent.opacity(0.45) : palette.cardBorder, lineWidth: highlighted ? 1.1 : 0.6)
                        .frame(width: 44, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(highlighted ? palette.accent : palette.inkPrimary)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: highlighted ? .semibold : .medium))
                    .foregroundStyle(highlighted ? palette.accent : palette.inkPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func secondaryCapsule(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.cardElevated.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Standalone HUD Subviews (isolates SwiftUI generic type metadata & stack depth on iOS)

private struct ReaderHUDOverlayView: View {
    let isVisible: Bool
    let book: Book
    let vm: ReaderViewModel
    let palette: AppSkinPalette
    let isListeningThisBook: Bool
    let isAutoPaging: Bool
    let isDarkPaper: Bool
    @Binding var draggingChapterIndex: Double?

    let onBack: () -> Void
    let onStopAutoPaging: () -> Void
    let onToggleBookmark: () -> Void
    let onOpenAICompanion: () -> Void
    let onOpenVocabulary: () -> Void
    let onOpenForeshadowing: () -> Void
    let canToggleSplitCompanion: Bool
    let isSplitCompanionOpen: Bool
    let onToggleSplitCompanion: () -> Void
    let onOpenSourceSwitch: () -> Void
    let onOpenInBookSearch: () -> Void
    let onOpenHighlightRules: () -> Void
    let onOpenContextualTypesetting: () -> Void
    let onWorkshopAction: (ReaderWorkshopAction) -> Void
    let onOpenEPUBIllustrations: () -> Void
    let onTriggerSourceCustomButton: (() -> Void)?
    let onTriggerSourceAuthor: (() -> Void)?
    let onTriggerSourcePayAction: (() -> Void)?
    let onToggleAutoPage: () -> Void
    let onDismissOverlays: () -> Void
    let onOpenTOC: () -> Void
    let onOpenComments: () -> Void
    let onOpenTTS: () -> Void
    let onRefreshChapter: () -> Void
    let onToggleNight: () -> Void
    let onOpenSettings: () -> Void
    let onQuickAction: (ReaderQuickActionID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if isVisible {
                ReaderHUDTopBarView(
                    bookTitle: book.title,
                    chapterTitle: vm.currentChapterTitle,
                    isLocalEPUB: book.sourceType == .localEPUB,
                    isBookmarked: vm.isCurrentPositionBookmarked,
                    isAutoPaging: isAutoPaging,
                    palette: palette,
                    onBack: onBack,
                    onStopAutoPaging: onStopAutoPaging,
                    onToggleBookmark: onToggleBookmark,
                    onOpenAICompanion: onOpenAICompanion,
                    onOpenVocabulary: onOpenVocabulary,
                    onOpenForeshadowing: onOpenForeshadowing,
                    canToggleSplitCompanion: canToggleSplitCompanion,
                    isSplitCompanionOpen: isSplitCompanionOpen,
                    onToggleSplitCompanion: onToggleSplitCompanion,
                    onOpenSourceSwitch: onOpenSourceSwitch,
                    onOpenInBookSearch: onOpenInBookSearch,
                    onOpenHighlightRules: onOpenHighlightRules,
                    onOpenContextualTypesetting: onOpenContextualTypesetting,
                    onWorkshopAction: onWorkshopAction,
                    onOpenEPUBIllustrations: onOpenEPUBIllustrations,
                    onTriggerSourceCustomButton: onTriggerSourceCustomButton,
                    onTriggerSourceAuthor: onTriggerSourceAuthor,
                    onTriggerSourcePayAction: onTriggerSourcePayAction,
                    onToggleAutoPage: onToggleAutoPage
                )
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .adaptiveHUDWidth()
                .transition(.move(edge: .top).combined(with: .opacity))

                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismissOverlays)

                VStack(spacing: 0) {
                    ReaderHUDQuickActionBar(palette: palette, onTrigger: onQuickAction)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .adaptiveHUDWidth()

                    ReaderHUDBottomDeckView(
                        vm: vm,
                        palette: palette,
                        isListeningThisBook: isListeningThisBook,
                        isDarkPaper: isDarkPaper,
                        draggingChapterIndex: $draggingChapterIndex,
                        onOpenTOC: onOpenTOC,
                        onOpenComments: onOpenComments,
                        onOpenTTS: onOpenTTS,
                        onRefreshChapter: onRefreshChapter,
                        onToggleNight: onToggleNight,
                        onOpenSettings: onOpenSettings
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
                    .adaptiveHUDWidth()
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .allowsHitTesting(isVisible)
        .animation(AppMotion.snappy, value: isVisible)
    }
}

private struct ReaderHUDTopBarView: View {
    let bookTitle: String
    let chapterTitle: String
    let isLocalEPUB: Bool
    let isBookmarked: Bool
    let isAutoPaging: Bool
    let palette: AppSkinPalette

    let onBack: () -> Void
    let onStopAutoPaging: () -> Void
    let onToggleBookmark: () -> Void
    let onOpenAICompanion: () -> Void
    let onOpenVocabulary: () -> Void
    let onOpenForeshadowing: () -> Void
    let canToggleSplitCompanion: Bool
    let isSplitCompanionOpen: Bool
    let onToggleSplitCompanion: () -> Void
    let onOpenSourceSwitch: () -> Void
    let onOpenInBookSearch: () -> Void
    let onOpenHighlightRules: () -> Void
    let onOpenContextualTypesetting: () -> Void
    let onWorkshopAction: (ReaderWorkshopAction) -> Void
    let onOpenEPUBIllustrations: () -> Void
    let onTriggerSourceCustomButton: (() -> Void)?
    let onTriggerSourceAuthor: (() -> Void)?
    let onTriggerSourcePayAction: (() -> Void)?
    let onToggleAutoPage: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                ReaderHUDBackPillView(
                    bookTitle: bookTitle,
                    chapterTitle: chapterTitle,
                    palette: palette,
                    onBack: onBack
                )

                Spacer(minLength: 8)

                if isAutoPaging {
                    Button(action: onStopAutoPaging) {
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

                if canToggleSplitCompanion {
                    Button(action: onToggleSplitCompanion) {
                        HStack(spacing: 5) {
                            ThemeSlotIconView(
                                slot: .readerSplitCompanion,
                                size: 13,
                                weight: .semibold,
                                fallbackSymbol: isSplitCompanionOpen ? "sidebar.right" : "rectangle.split.2x1"
                            )
                            Text(isSplitCompanionOpen ? "收起伴读" : "双栏伴读")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(isSplitCompanionOpen ? palette.accent : palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换双栏伴读侧栏")
                }

                ReaderHUDMoreMenuView(
                    isLocalEPUB: isLocalEPUB,
                    isBookmarked: isBookmarked,
                    isAutoPaging: isAutoPaging,
                    palette: palette,
                    onToggleBookmark: onToggleBookmark,
                    onOpenAICompanion: onOpenAICompanion,
                    onOpenVocabulary: onOpenVocabulary,
                    onOpenForeshadowing: onOpenForeshadowing,
                    onOpenSourceSwitch: onOpenSourceSwitch,
                    onOpenInBookSearch: onOpenInBookSearch,
                    onOpenHighlightRules: onOpenHighlightRules,
                    onOpenContextualTypesetting: onOpenContextualTypesetting,
                    onWorkshopAction: onWorkshopAction,
                    onOpenEPUBIllustrations: onOpenEPUBIllustrations,
                    onTriggerSourceCustomButton: onTriggerSourceCustomButton,
                    onTriggerSourceAuthor: onTriggerSourceAuthor,
                    onTriggerSourcePayAction: onTriggerSourcePayAction,
                    onToggleAutoPage: onToggleAutoPage
                )
            }
        }
    }
}

private struct ReaderHUDBackPillView: View {
    let bookTitle: String
    let chapterTitle: String
    let palette: AppSkinPalette
    let onBack: () -> Void

    var body: some View {
        Button(action: onBack) {
            HStack(spacing: 8) {
                ThemeSlotIconView(slot: .readerBack, size: 15, weight: .semibold)
                    .foregroundStyle(palette.inkPrimary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(bookTitle)
                        .font(.appTitle(size: 14.5, weight: .semibold, palette: palette))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(chapterTitle)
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
    }
}

private struct ReaderHUDMoreMenuView: View {
    let isLocalEPUB: Bool
    let isBookmarked: Bool
    let isAutoPaging: Bool
    let palette: AppSkinPalette

    let onToggleBookmark: () -> Void
    let onOpenAICompanion: () -> Void
    let onOpenVocabulary: () -> Void
    let onOpenForeshadowing: () -> Void
    let onOpenSourceSwitch: () -> Void
    let onOpenInBookSearch: () -> Void
    let onOpenHighlightRules: () -> Void
    let onOpenContextualTypesetting: () -> Void
    let onWorkshopAction: (ReaderWorkshopAction) -> Void
    let onOpenEPUBIllustrations: () -> Void
    let onTriggerSourceCustomButton: (() -> Void)?
    let onTriggerSourceAuthor: (() -> Void)?
    let onTriggerSourcePayAction: (() -> Void)?
    let onToggleAutoPage: () -> Void

    var body: some View {
        Menu {
            Button(action: onToggleBookmark) {
                ThemeMenuLabel(
                    title: isBookmarked ? "取消本页书签" : "添加本页书签",
                    slot: .readerBookmark,
                    fallbackSymbol: isBookmarked ? "bookmark.fill" : "bookmark"
                )
            }

            Button(action: onOpenAICompanion) {
                ThemeMenuLabel(title: "AI 伴读助手", slot: .readerAI)
            }

            Button(action: onOpenVocabulary) {
                Label("翻译与生词本", systemImage: "character.book.closed")
            }

            Button(action: onOpenForeshadowing) {
                Label("伏笔与线索本", systemImage: "sparkle.magnifyingglass")
            }

            Button(action: onOpenSourceSwitch) {
                ThemeMenuLabel(title: "切换书源", slot: .readerSourceSwitch)
            }

            Button(action: onOpenInBookSearch) {
                ThemeMenuLabel(title: "书内搜索", slot: .readerSearch)
            }

            Button(action: onOpenHighlightRules) {
                ThemeMenuLabel(title: "正文高亮规则", slot: .readerHighlight)
            }

            Button(action: onOpenContextualTypesetting) {
                Label("语境排版", systemImage: "sparkles.rectangle.stack")
            }

            Menu {
                Button { onWorkshopAction(.immersionTools) } label: {
                    Label("沉浸与视觉工坊（仿生/标尺/氛围/纸音）", systemImage: "eye.circle")
                }
                Button { onWorkshopAction(.rsvpSpeedReader) } label: {
                    Label("RSVP 闪读速览", systemImage: "bolt.horizontal.fill")
                }
                Button { onWorkshopAction(.worldbuildingCodex) } label: {
                    Label("世界观与境界词典", systemImage: "stairs")
                }
                Button { onWorkshopAction(.storyPacingRadar) } label: {
                    Label("剧情燃点与时间轴", systemImage: "waveform.path.ecg")
                }
                Button { onWorkshopAction(.chapterDiff) } label: {
                    Label("多版本章节 Diff 校验", systemImage: "doc.on.doc")
                }
                Button { onWorkshopAction(.physicalBookBridge) } label: {
                    Label("纸书拍照接续 / OCR", systemImage: "camera.viewfinder")
                }
                Button { onWorkshopAction(.focusRitual) } label: {
                    Label("焚香 / 沙漏专注挑战", systemImage: "flame.fill")
                }
                Button { onWorkshopAction(.spacedRepetition) } label: {
                    Label("记忆曲线复习卡片", systemImage: "brain.head.profile")
                }
                Divider()
                Button { onWorkshopAction(.panicScreen) } label: {
                    Label("伪装屏（老板键）", systemImage: "eye.slash.fill")
                }
            } label: {
                Label("阅读工坊与拓展", systemImage: "wand.and.stars")
            }

            if isLocalEPUB {
                Button(action: onOpenEPUBIllustrations) {
                    Label("本章插图", systemImage: "photo.on.rectangle")
                }
            }

            if onTriggerSourceCustomButton != nil || onTriggerSourceAuthor != nil || onTriggerSourcePayAction != nil {
                Divider()
                if let onTriggerSourceCustomButton {
                    Button(action: onTriggerSourceCustomButton) {
                        Label("源站章节讨论", systemImage: "bubble.left.and.bubble.right")
                    }
                }
                if let onTriggerSourceAuthor {
                    Button(action: onTriggerSourceAuthor) {
                        Label("查看作者主页", systemImage: "person.text.rectangle")
                    }
                }
                if let onTriggerSourcePayAction {
                    Button(action: onTriggerSourcePayAction) {
                        Label("购买 / 解锁本章", systemImage: "cart.badge.plus")
                    }
                }
            }

            Divider()

            Button(action: onToggleAutoPage) {
                ThemeMenuLabel(
                    title: isAutoPaging ? "停止自动翻页" : "开启自动翻页",
                    slot: .readerAutoPage,
                    fallbackSymbol: isAutoPaging ? "pause.circle" : "play.circle"
                )
            }
        } label: {
            ThemeSlotIconView(slot: .readerMore, size: 16, weight: .semibold)
                .foregroundStyle(palette.inkPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .liquidGlassSurface(palette, in: Circle(), interactive: true)
        }
        .accessibilityLabel("更多阅读操作")
    }
}

private struct ReaderHUDBottomDeckView: View {
    let vm: ReaderViewModel
    let palette: AppSkinPalette
    let isListeningThisBook: Bool
    let isDarkPaper: Bool
    @Binding var draggingChapterIndex: Double?

    let onOpenTOC: () -> Void
    let onOpenComments: () -> Void
    let onOpenTTS: () -> Void
    let onRefreshChapter: () -> Void
    let onToggleNight: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if vm.chapters.count > 1 || vm.pageSlices.count > 1 {
                ReaderHUDChapterSliderView(
                    vm: vm,
                    palette: palette,
                    draggingChapterIndex: $draggingChapterIndex
                )
                Divider().opacity(0.24)
            }

            HStack(spacing: 0) {
                hudActionButton(title: "目录", slot: .readerTOC, action: onOpenTOC)
                hudActionButton(
                    title: "章评",
                    slot: .readerComments,
                    badgeCount: vm.totalChapterCommentCount,
                    action: onOpenComments
                )
                hudActionButton(
                    title: isListeningThisBook ? "听书页" : "听书",
                    slot: .readerTTS,
                    fallbackSymbol: isListeningThisBook ? "waveform" : "headphones",
                    isHighlighted: isListeningThisBook,
                    action: onOpenTTS
                )
                hudActionButton(
                    title: "刷新",
                    slot: .readerRefresh,
                    action: onRefreshChapter
                )
                .disabled(vm.isChapterLoadInFlight)
                .opacity(vm.isChapterLoadInFlight ? 0.45 : 1)
                hudActionButton(
                    title: isDarkPaper ? "日间" : "夜间",
                    slot: .readerNight,
                    fallbackSymbol: isDarkPaper ? "sun.max.fill" : "moon.fill",
                    action: onToggleNight
                )
                hudActionButton(
                    title: "设置",
                    slot: .readerTypography,
                    fallbackSymbol: "textformat.size",
                    action: onOpenSettings
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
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

private struct ReaderHUDChapterSliderView: View {
    let vm: ReaderViewModel
    let palette: AppSkinPalette
    @Binding var draggingChapterIndex: Double?

    var body: some View {
        let pageCount = max(1, vm.pageSlices.count)
        let hasMultiplePages = pageCount > 1
        let maxPageIndex = Double(max(1, pageCount - 1))
        let isDragging = draggingChapterIndex != nil
        let displayedPageIndex: Int = {
            guard hasMultiplePages else { return 0 }
            let raw = draggingChapterIndex ?? Double(vm.currentPageIndex)
            return min(max(0, Int(raw.rounded())), pageCount - 1)
        }()
        let focusTimer = ReadingFocusTimer.shared

        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if !vm.currentChapterTitle.isEmpty {
                    Text(vm.currentChapterTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    if !vm.pageSlices.isEmpty {
                        Text("第 \(displayedPageIndex + 1)/\(pageCount) 页")
                            .font(.caption2.monospacedDigit().weight(isDragging ? .semibold : .regular))
                            .foregroundStyle(isDragging ? palette.accent : palette.inkMuted)
                    }
                    let eta = vm.chapterRemainingETAText
                    if !eta.isEmpty, !isDragging {
                        Text("· \(eta)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                .layoutPriority(1)

                if let focusText = focusTimer.formattedRemaining {
                    Button {
                        focusTimer.stop()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "timer")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(focusText)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消护眼专注倒计时")
                }
            }
            .padding(.horizontal, 8)

            HStack(spacing: 10) {
                Button {
                    draggingChapterIndex = nil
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

                Slider(
                    value: Binding(
                        get: {
                            guard hasMultiplePages else { return 0 }
                            let raw = draggingChapterIndex ?? Double(vm.currentPageIndex)
                            return min(max(0, raw), maxPageIndex)
                        },
                        set: { newValue in
                            guard hasMultiplePages else { return }
                            draggingChapterIndex = min(max(0, newValue), maxPageIndex)
                        }
                    ),
                    in: 0...maxPageIndex,
                    step: 1,
                    onEditingChanged: { editing in
                        guard !editing, let pending = draggingChapterIndex else { return }
                        let targetPage = min(max(0, Int(pending.rounded())), pageCount - 1)
                        draggingChapterIndex = nil
                        if targetPage != vm.currentPageIndex {
                            vm.jumpToPage(targetPage)
                        }
                    }
                )
                .tint(palette.accent)
                .disabled(!hasMultiplePages)
                .accessibilityLabel("当前章节页码进度")

                Button {
                    draggingChapterIndex = nil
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
        }
        .onChange(of: vm.currentChapterIndex) { _, _ in
            draggingChapterIndex = nil
        }
    }
}

struct ReaderAutoPageControlPill: View {
    let palette: AppSkinPalette
    let intervalSeconds: Double
    let isPaused: Bool
    let onAdjustInterval: (Double) -> Void
    let onTogglePause: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 4) {
                Button {
                    onAdjustInterval(-1)
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(intervalSeconds <= 2 ? palette.inkMuted : palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(intervalSeconds <= 2)
                .buttonStyle(.plain)
                .accessibilityLabel("加快自动翻页")

                Text(isPaused ? "已暂停 · \(Int(intervalSeconds))s" : "\(Int(intervalSeconds))s/页")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(minWidth: 56)

                Button {
                    onAdjustInterval(1)
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(intervalSeconds >= 30 ? palette.inkMuted : palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(intervalSeconds >= 30)
                .buttonStyle(.plain)
                .accessibilityLabel("减慢自动翻页")

                Divider()
                    .frame(height: 18)
                    .opacity(0.28)

                Button(action: onTogglePause) {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPaused ? "继续自动翻页" : "暂停自动翻页")

                Button(action: onStop) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出自动翻页")
            }
            .padding(.horizontal, 6)
            .liquidGlassSurface(palette, in: Capsule())
            .shadow(color: palette.shelfShadow, radius: 10, y: 4)
            .padding(.bottom, 22)
        }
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
