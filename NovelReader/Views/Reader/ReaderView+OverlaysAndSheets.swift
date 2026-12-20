import SwiftUI

extension ReaderView {
    @ViewBuilder
    func readerOverlayStack(vm: ReaderViewModel) -> some View {
        ZStack {
                ChapterOfflineTranslationBridgeView()
                ThemeAutoRuleHostView(book: book)
                ChapterDwellTrackerHostView(
                    bookID: book.id,
                    chapterIndex: vm.currentChapterIndex,
                    highlightCount: vm.currentChapterLocalNotes.count
                )

                ReadingRecapFloatingHostView(
                    book: book,
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    initialLastReadAt: initialLastReadAt,
                    palette: palette,
                    hidden: showHUD || showSettings || PanicScreenStore.shared.isActive
                )

                SilentFailoverToastHostView(
                    bookID: book.id,
                    palette: palette,
                    hidden: showHUD || showSettings || PanicScreenStore.shared.isActive
                ) {
                    autoSwitchSourceOnOpen = true
                    showSourceSwitch = true
                }

                if book.sourceType == .localEPUB, vm.chapters.indices.contains(vm.currentChapterIndex) {
                    EPUBFootnoteFloatingHostView(
                        bookID: book.id,
                        chapterURL: vm.chapters[vm.currentChapterIndex].url,
                        palette: palette,
                        hidden: showHUD || showSettings || PanicScreenStore.shared.isActive
                    )
                }

                if ReadingEnhancementStore.shared.readingRulerEnabled && !settings.verticalWritingEnabled && !showHUD && !showSettings && !PanicScreenStore.shared.isActive {
                    ReadingRulerOverlayView(store: ReadingEnhancementStore.shared, palette: palette)
                }

                if (FocusRitualStore.shared.isRunning || FocusRitualStore.shared.showCompletionSealBanner) && !showHUD && !PanicScreenStore.shared.isActive {
                    FocusRitualOverlayBar(store: FocusRitualStore.shared, palette: palette)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let issue = chapterQualityIssue, !showHUD && !showSettings && !PanicScreenStore.shared.isActive {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(issue.summary)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text(issue.detail)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if book.isOnlineNovel {
                                Button("一键换源") {
                                    chapterQualityIssue = nil
                                    autoSwitchSourceOnOpen = true
                                    showSourceSwitch = true
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(palette.accent, in: Capsule())
                                .buttonStyle(.plain)
                            }
                            Button {
                                chapterQualityIssue = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 16)
                        .padding(.top, 52)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if (showSettings && !showHUD) || selectedParagraph != nil || selectedText != nil || characterLookupRequest != nil || inlineTranslationText != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            characterLookupRequest = nil
                            inlineTranslationText = nil
                            dismissAllReaderOverlays()
                        }
                }

                if let lookup = characterLookupRequest {
                    ReaderCharacterQuickLookupCard(
                        bookID: book.id,
                        bookTitle: book.title,
                        currentChapterIndex: vm.currentChapterIndex,
                        entries: lookup.entries,
                        fallbackQuery: lookup.fallbackQuery,
                        palette: palette,
                        onOpenFullGraph: {
                            characterLookupRequest = nil
                            showCharacterGraph = true
                        },
                        onOpenSpoilerFreeRecall: { query in
                            characterLookupRequest = nil
                            spoilerFreeRecallTerm = query
                        },
                        onHighlightRuleAdded: { addedName in
                            vm.applyTypographyChange()
                            showQuickToast("已将「\(addedName)」加入本书人名微胶囊")
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                characterLookupRequest = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let translationSource = inlineTranslationText {
                    InlineTranslationCard(
                        sourceText: translationSource,
                        palette: palette,
                        onRequestAITranslation: { prompt in
                            inlineTranslationText = nil
                            aiCompanionInitialQuery = prompt
                            showAICompanion = true
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                inlineTranslationText = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let selected = selectedText {
                    textSelectionDock(selection: selected, vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let para = selectedParagraph {
                    paragraphActionDock(para: para, vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showHUD {
                    hudOverlay(vm: vm)
                        .transition(.opacity)
                } else if ttsPlayer.isActive {
                    TTSFloatingReaderOrb(
                        player: ttsPlayer,
                        palette: palette,
                        onExpandFullPlayer: {
                            showAudioPlayer = true
                        },
                        onClose: {
                            ttsPlayer.stop()
                            syncVolumeMonitor(vm: vm)
                        }
                    )
                    .transition(.opacity)
                } else if isAutoPaging {
                    ReaderAutoPageControlPill(
                        palette: palette,
                        intervalSeconds: settings.autoPageIntervalSeconds,
                        isPaused: isAutoPagePaused,
                        onAdjustInterval: { delta in adjustAutoPageInterval(by: delta, vm: vm) },
                        onTogglePause: { toggleAutoPagePause(vm: vm) },
                        onStop: { stopAutoPaging() }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showSerialEndBanner {
                    VStack {
                        Spacer()
                        Button {
                            serialEndBannerTask?.cancel()
                            withAnimation(AppMotion.snappy) { showSerialEndBanner = false }
                            showCompletionCard = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bookmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.accent)
                                Text("已读至最新章 · 查看阅读纪念卡 ›")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                            .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 18)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // Left-edge vertical brightness gesture strip
                if settings.brightnessGestureEnabled && !showHUD && !showSettings {
                    HStack {
                        Color.clear
                            .frame(width: 26)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 12)
                                    .onChanged { value in
                                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                                        adjustBrightness(verticalTranslation: value.translation.height)
                                    }
                                    .onEnded { _ in
                                        dragStartBrightness = nil
                                        scheduleHideBrightnessHUD()
                                    }
                            )
                        Spacer()
                    }
                    .ignoresSafeArea()
                }

                // Eye-rest Pomodoro completion glass banner (isolated subview so 1Hz ticks never re-render ReaderView)
                ReadingFocusCompletedBannerHostView(palette: palette)

                // Quick action toast pill (e.g. Copy / Purify feedback)
                if let toast = quickToast {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .liquidGlassSurface(palette, in: Capsule())
                            .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                            .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Brightness visual HUD pill
                if let brightness = brightnessHUDValue {
                    VStack {
                        HStack(spacing: 10) {
                            Image(systemName: brightness > 0.5 ? "sun.max.fill" : "sun.min.fill")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            ProgressView(value: Double(brightness))
                                .tint(palette.accent)
                                .frame(width: 110)
                            Text("\(Int(brightness * 100))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .liquidGlassSurface(palette, in: Capsule())
                        .shadow(color: palette.shelfShadow.opacity(0.14), radius: 10, y: 4)
                        .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                if PanicScreenStore.shared.isActive {
                    PanicScreenOverlayView(store: PanicScreenStore.shared)
                        .zIndex(999)
                }
        }
        .animation(.easeInOut(duration: 0.2), value: isAutoPaging)
        .animation(.easeInOut(duration: 0.2), value: ttsPlayer.isActive)
    }

    var readerRootStage: some View {
        AnyView(readerMediaCoversStage)
        .sheet(isPresented: $showTOC) {
            if let vm = viewModel {
                ReaderTOCView(
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    isRefreshing: vm.isRefreshingTOC,
                    refreshMessage: vm.tocRefreshMessage,
                    onRefreshTOC: {
                        Task { await vm.refreshTOC() }
                    },
                    preloadTargetCount: (book.sourceType == .customAPI || book.sourceType == .legadoSource)
                        ? settings.chapterPreloadCount : nil,
                    onQuickCacheChapters: (book.sourceType == .customAPI || book.sourceType == .legadoSource)
                        ? { limit in
                            guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                            vm.enqueueOfflineChapters(limit: limit)
                        } : nil,
                    lightweightChapterRows: true,
                    bookmarks: appPrivacyLocked || vm.isPrivacyLocked ? [] : book.sortedBookmarks,
                    notes: appPrivacyLocked ? [] : vm.tocNotes,
                    onSelectBookmark: { bookmark in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked,
                              book.bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
                        showTOC = false
                        showHUD = false
                        Task { await vm.jumpToBookmark(bookmark) }
                    },
                    onDeleteBookmark: { bookmark in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked,
                              book.bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
                        vm.deleteBookmark(bookmark)
                    },
                    onSelectNote: { note in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                        showTOC = false
                        showHUD = false
                        Task { await vm.jumpToLocalNote(note) }
                    },
                    onDeleteNote: { note in
                        guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                        vm.deleteLocalNote(note)
                    }
                ) { targetIndex in
                    guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                    showTOC = false
                    showHUD = false
                    Task { await vm.loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false) }
                }
                .environment(\.appPrivacyLocked, appPrivacyLocked || vm.isPrivacyLocked)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
        }
        .sheet(isPresented: $showSourceSwitch, onDismiss: {
            autoSwitchSourceOnOpen = false
        }) {
            if let vm = viewModel {
                SourceSwitchSheet(
                    book: book,
                    currentChapterTitle: vm.currentChapterTitle,
                    autoSwitchBest: autoSwitchSourceOnOpen
                ) {
                    Task { await vm.reloadAfterSourceSwitch() }
                }
            }
        }
        .sheet(isPresented: $showInBookSearch) {
            if let vm = viewModel {
                InBookSearchSheet(book: book, chapters: vm.chapters) { match in
                    showHUD = false
                    Task { await vm.loadSearchMatch(match) }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(
                bookID: book.id,
                bookTitle: book.title,
                isAutoPaging: isAutoPaging,
                onToggleAutoPaging: {
                    showSettings = false
                    if isAutoPaging {
                        stopAutoPaging()
                    } else if let vm = viewModel {
                        startAutoPaging(vm: vm)
                    }
                },
                onOpenInBookSearch: {
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showInBookSearch = true
                    }
                },
                canBatchCache: book.sourceType == .customAPI || book.sourceType == .legadoSource,
                isBatchCaching: viewModel?.isBatchCaching ?? false,
                batchCacheCompleted: viewModel?.batchCacheCompleted ?? 0,
                batchCacheTotal: viewModel?.batchCacheTotal ?? 0,
                onBatchCache: { limit in
                    guard let vm = viewModel, !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                    vm.enqueueOfflineChapters(limit: limit)
                    showSettings = false
                    showQuickToast(vm.tocRefreshMessage ?? "已加入下载中心")
                },
                onCancelBatchCache: { viewModel?.cancelBatchCache() },
                onPurificationRulesChanged: {
                    if let vm = viewModel {
                        Task {
                            _ = await vm.loadChapter(at: vm.currentChapterIndex, targetCharOffset: vm.currentCharOffset, ignoreCache: true)
                        }
                    }
                }
            ) {
                viewModel?.applyTypographyChange()
            }
            .presentationDetents([.height(550), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .height(550)))
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .sheet(item: $activeCommentSelection) { selection in
            if let vm = viewModel {
                ChapterCommentsSheet(
                    chapterTitle: vm.currentChapterTitle,
                    anchorID: selection.anchor.id,
                    sourceKey: book.sourceType.isLegadoBacked ? book.sourceIdentifier : nil,
                    chapterGodHighlights: vm.chapterGodHighlights,
                    localNotes: vm.localNotes(for: selection.anchor.paragraphIndex).map {
                        ChapterCommentsSheet.LocalNoteRow(
                            id: $0.id,
                            content: $0.content,
                            paragraphExcerpt: $0.paragraphExcerpt,
                            createdAt: $0.createdAt
                        )
                    },
                    onAddLocalNote: { content in
                        vm.submitLocalNote(content, for: selection)
                    },
                    onDeleteLocalNote: { noteID in
                        guard vm.commentAnchor(for: selection) != nil else { return }
                        guard let note = vm.currentChapterLocalNotes.first(where: { $0.id == noteID }) else { return }
                        vm.deleteLocalNote(note)
                    },
                    commentAnchorProvider: { _ in
                        vm.commentAnchor(for: selection)
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var readerMediaCoversStage: some View {
        AnyView(readerLifecycleStage)
        .sheet(item: $quoteCardParagraph) { para in
            QuoteCardSheet(
                excerpt: para.text,
                noteText: viewModel?.localNotes(for: para.index).first(where: { !$0.content.isEmpty })?.content ?? "",
                bookTitle: book.title,
                author: book.author,
                chapterTitle: viewModel?.currentChapterTitle ?? ""
            )
        }
        .sheet(isPresented: $showIllustrationGallery) {
            EPUBIllustrationGallery(urls: illustrationURLs, chapterTitle: viewModel?.currentChapterTitle ?? "")
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAICompanion) {
            if let vm = viewModel {
                AIReadingCompanionSheet(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    currentChapterText: vm.aiReadContextText,
                    initialQuery: aiCompanionInitialQuery
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: Binding(
            get: { inlineCorrectionTarget != nil },
            set: { if !$0 { inlineCorrectionTarget = nil } }
        )) {
            if let vm = viewModel, let target = inlineCorrectionTarget {
                InlineTextCorrectionSheet(
                    originalText: target,
                    previewStats: vm.previewInlineCorrectionMatchCount(for: target),
                    onApply: { orig, repl, scope in
                        let hits = vm.applyInlineTextCorrection(original: orig, replacement: repl, scope: scope)
                        showQuickToast(scope == .bookReplaceRule ? "已写入本书替换规则（命中 \(hits) 处）" : "已修正当前章正文")
                        return hits
                    }
                )
            }
        }
        .sheet(isPresented: $showVocabularySheet) {
            VocabularySheet(
                initialText: vocabularySeedTerm,
                contextSentence: vocabularySeedContext,
                bookTitle: book.title
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showForeshadowingSheet) {
            if let vm = viewModel {
                ForeshadowingTrackerSheet(
                    bookID: book.id,
                    bookTitle: book.title,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    seedExcerpt: foreshadowingSeedExcerpt
                ) { targetChapterIdx in
                    showHUD = false
                    Task {
                        _ = await vm.loadChapter(at: targetChapterIdx, targetCharOffset: 0, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showHighlightRules, onDismiss: {
            viewModel?.applyTypographyChange()
        }) {
            HighlightRulesView(
                currentBookID: book.id,
                currentBookTitle: book.title,
                sampleTextForScan: viewModel?.aiReadContextText ?? "",
                isSheet: true
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showContextualTypesetting, onDismiss: {
            viewModel?.applyTypographyChange()
        }) {
            ContextualTypesettingView(isSheet: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showImmersionTools) {
            ReadingImmersionToolsSheet(
                store: ReadingEnhancementStore.shared,
                onTypographyChanged: { viewModel?.applyTypographyChange() },
                onOpenRSVP: { showRSVPSpeedReader = true },
                onOpenFocusRitual: { showFocusRitualSetup = true },
                onActivatePanicScreen: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        PanicScreenStore.shared.isActive = true
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showRSVPSpeedReader) {
            if let vm = viewModel {
                RSVPSpeedReaderSheet(
                    chapterTitle: vm.currentChapterTitle,
                    chapterText: vm.currentChapterText
                ) { offset in
                    Task {
                        _ = await vm.loadChapter(at: vm.currentChapterIndex, targetCharOffset: offset, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showWorldbuildingCodex) {
            WorldbuildingCodexSheet(
                bookID: book.id,
                bookTitle: book.title,
                currentChapterText: viewModel?.currentChapterText ?? "",
                book: book,
                currentChapterIndex: viewModel?.currentChapterIndex ?? book.currentChapterIndex,
                onJumpToChapter: { targetIdx, charOffset in
                    showHUD = false
                    if let vm = viewModel {
                        Task {
                            _ = await vm.loadChapter(at: targetIdx, targetCharOffset: charOffset, jumpToLastPage: false)
                        }
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showStoryPacingRadar) {
            if let vm = viewModel {
                StoryPacingRadarSheet(
                    bookID: book.id,
                    bookTitle: book.title,
                    chapters: vm.chapters.map {
                        ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                    },
                    bookmarks: book.sortedBookmarks,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle
                ) { targetIdx in
                    Task {
                        _ = await vm.loadChapter(at: targetIdx, targetCharOffset: 0, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showChapterDiff) {
            if let vm = viewModel {
                ChapterDiffSheet(
                    chapterTitle: vm.currentChapterTitle,
                    currentText: vm.currentChapterText
                ) { adoptedText in
                    if vm.chapters.indices.contains(vm.currentChapterIndex) {
                        let chapter = vm.chapters[vm.currentChapterIndex]
                        chapter.cachedContent = adoptedText
                        try? modelContext.save()
                        vm.prepaginatedNeighbors.removeValue(forKey: chapter.id)
                        Task {
                            _ = await vm.loadChapter(
                                at: vm.currentChapterIndex,
                                targetCharOffset: 0,
                                jumpToLastPage: false,
                                ignoreCache: false
                            )
                        }
                        showQuickToast("已采用对比版本覆盖本章缓存")
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showPhysicalBookBridge) {
            if let vm = viewModel {
                PhysicalBookBridgeSheet(
                    bookTitle: book.title,
                    onLocateTextInBook: { anchor in
                        showInBookSearch = true
                        if !anchor.isEmpty {
                            UIPasteboard.general.string = anchor
                            showQuickToast("已复制识别锚点，可直接粘贴定位")
                        }
                    },
                    onSaveAsQuoteNote: { quoteText in
                        let bm = Bookmark(
                            chapterIndex: vm.currentChapterIndex,
                            chapterTitle: vm.currentChapterTitle,
                            charOffset: vm.currentCharOffset,
                            excerpt: quoteText
                        )
                        book.bookmarks.append(bm)
                        try? modelContext.save()
                        showQuickToast("已将纸书摘录存入本书书签")
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showFocusRitualSetup) {
            FocusRitualSetupSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSpacedRepetition) {
            let bookHighlights = book.sortedBookmarks.map { bm in
                (id: bm.id.uuidString, excerpt: bm.excerpt, note: "", bookTitle: book.title)
            }
            SpacedRepetitionReviewSheet(extraHighlights: bookHighlights)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCompletionCard) {
            BookCompletionCardSheet(book: book)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCharacterGraph) {
            if let vm = viewModel {
                CharacterRelationGraphSheet(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex
                ) { targetChapterIdx, charOffset in
                    showHUD = false
                    Task {
                        _ = await vm.loadChapter(at: targetChapterIdx, targetCharOffset: charOffset, jumpToLastPage: false)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: Binding(
            get: { spoilerFreeRecallTerm != nil },
            set: { if !$0 { spoilerFreeRecallTerm = nil } }
        )) {
            if let term = spoilerFreeRecallTerm, let vm = viewModel {
                SpoilerFreeRecallSheet(
                    query: term,
                    book: book,
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex
                ) { targetChapterIndex, charOffset in
                    showHUD = false
                    Task {
                        _ = await vm.loadChapter(at: targetChapterIndex, targetCharOffset: charOffset, jumpToLastPage: false)
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showAudioPlayer, onDismiss: {
            if viewModel?.detectedAudioStream != nil {
                dismiss()
            }
        }) {
            AudiobookPlayerView {
                showAudioPlayer = false
            }
        }
        .fullScreenCover(isPresented: $showMangaReader, onDismiss: {
            if viewModel?.detectedMangaImages != nil {
                dismiss()
            }
        }) {
            MangaReaderView(book: book, initialImages: viewModel?.detectedMangaImages)
        }
        .fullScreenCover(isPresented: $showVideoPlayer, onDismiss: {
            if viewModel?.detectedVideoStream != nil {
                dismiss()
            }
        }) {
            VideoPlayerView(book: book, initialStream: viewModel?.detectedVideoStream)
        }
        .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
            Button("加入书架") {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                dismiss()
            }
            Button("不加入", role: .destructive) {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                viewModel?.flushProgressSave(updateLastReadAt: false)
                BookshelfPreviewCoordinator.discardPreviewBook(
                    book,
                    in: modelContext,
                    ttsPlayer: ttsPlayer,
                    themeManager: themeManager
                )
                dismiss()
            }
            Button("继续阅读", role: .cancel) {}
        } message: {
            Text("是否将《\(book.title)》加入书架，保留当前阅读进度？")
        }
    }
}

/// Isolated Pomodoro completion banner so 1Hz `ReadingFocusTimer.shared.state` ticks never invalidate `ReaderView.body`.
private struct ReadingFocusCompletedBannerHostView: View {
    let palette: AppSkinPalette

    private let timer = ReadingFocusTimer.shared

    var body: some View {
        if case .completed(let mins) = timer.state {
            VStack {
                HStack(spacing: 10) {
                    Image(systemName: "eye.circle.fill")
                        .font(.title3)
                        .foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已专注阅读 \(mins) 分钟")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("远眺 20 秒让眼睛休息一下")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Spacer(minLength: 4)
                    Button("再设 \(mins)分") {
                        timer.start(minutes: mins)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)

                    Button("知道了") {
                        timer.dismissCompletedNotice()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(palette.accent, in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: palette.shelfShadow, radius: 12, y: 4)
                .padding(.horizontal, 16)
                .padding(.top, 56)
                Spacer()
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
