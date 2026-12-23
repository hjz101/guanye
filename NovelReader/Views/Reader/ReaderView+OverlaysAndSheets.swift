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
                    hidden: showHUD || sheetRouter.isSettingsPresented || PanicScreenStore.shared.isActive,
                    onOpenAICompanion: { seed in
                        sheetRouter.present(.aiCompanion(initialQuery: seed))
                    }
                )

                ReaderAIMascotOrbHostView(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    currentChapterParagraphs: vm.cleanedParagraphs,
                    currentChapterReadText: vm.aiReadContextText,
                    palette: palette,
                    hidden: showHUD
                        || sheetRouter.isSettingsPresented
                        || PanicScreenStore.shared.isActive
                        || selectedText != nil
                        || selectedParagraph != nil
                        || inlineAIQuery != nil
                        || characterLookupRequest != nil
                        || inlineTranslationText != nil
                        || isAutoPaging
                        || showSerialEndBanner,
                    ttsPlayer: ttsPlayer,
                    onStartTTS: {
                        startTTSForCurrentChapter(vm: vm)
                    },
                    onExpandFullAudioPlayer: {
                        showAudioPlayer = true
                    },
                    onCloseTTS: {
                        ttsPlayer.stop()
                        syncVolumeMonitor(vm: vm)
                    },
                    onOpenCompanion: {
                        sheetRouter.present(.aiCompanion(initialQuery: ""))
                    },
                    onSimulatedCommentsUpdated: {
                        vm.refreshSimulatedCommentsAndRepaginate()
                    },
                    onJumpToChapter: { chapterIndex in
                        Task {
                            _ = await vm.loadChapter(at: chapterIndex, targetCharOffset: 0, jumpToLastPage: false)
                        }
                    }
                )

                SilentFailoverToastHostView(
                    bookID: book.id,
                    palette: palette,
                    hidden: showHUD || sheetRouter.isSettingsPresented || PanicScreenStore.shared.isActive
                ) {
                    sheetRouter.present(.sourceSwitch(autoSwitchBest: true))
                }

                if book.sourceType == .localEPUB, vm.chapters.indices.contains(vm.currentChapterIndex) {
                    EPUBFootnoteFloatingHostView(
                        bookID: book.id,
                        chapterURL: vm.chapters[vm.currentChapterIndex].url,
                        palette: palette,
                        hidden: showHUD || sheetRouter.isSettingsPresented || PanicScreenStore.shared.isActive
                    )
                }

                if ReadingEnhancementStore.shared.readingRulerEnabled && !settings.verticalWritingEnabled && !showHUD && !sheetRouter.isSettingsPresented && !PanicScreenStore.shared.isActive {
                    ReadingRulerOverlayView(store: ReadingEnhancementStore.shared, palette: palette)
                }

                if (FocusRitualStore.shared.isRunning || FocusRitualStore.shared.showCompletionSealBanner) && !showHUD && !PanicScreenStore.shared.isActive {
                    FocusRitualOverlayBar(store: FocusRitualStore.shared, palette: palette)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let issue = chapterQualityIssue, !showHUD && !sheetRouter.isSettingsPresented && !PanicScreenStore.shared.isActive {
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
                                    sheetRouter.present(.sourceSwitch(autoSwitchBest: true))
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

                if (sheetRouter.isSettingsPresented && !showHUD) || selectedParagraph != nil || selectedText != nil || characterLookupRequest != nil || inlineTranslationText != nil || inlineAIQuery != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            characterLookupRequest = nil
                            inlineTranslationText = nil
                            inlineAIQuery = nil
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
                            sheetRouter.present(.characterGraph)
                        },
                        onOpenSpoilerFreeRecall: { query in
                            characterLookupRequest = nil
                            sheetRouter.present(.spoilerFreeRecall(query))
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
                            sheetRouter.present(.aiCompanion(initialQuery: prompt))
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                inlineTranslationText = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let inlineTarget = inlineAIQuery {
                    ReaderInlineAIQuickCard(
                        book: book,
                        currentChapterIndex: vm.currentChapterIndex,
                        currentChapterTitle: vm.currentChapterTitle,
                        currentReadText: vm.aiReadContextText,
                        selectedText: inlineTarget.text,
                        surroundingExcerpt: ReaderTextSelectionResolver.context(
                            in: inlineTarget.pageText,
                            around: inlineTarget.range
                        ),
                        palette: palette,
                        onOpenFullCompanion: { excerpt in
                            inlineAIQuery = nil
                            sheetRouter.present(.aiCompanion(initialQuery: excerpt))
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                inlineAIQuery = nil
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
                            sheetRouter.present(.completionCard)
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
                if settings.brightnessGestureEnabled && !showHUD && !sheetRouter.isSettingsPresented {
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
            .sheet(item: $sheetRouter.activeSheet, onDismiss: {
                if let dismissed = sheetRouter.handleSheetDismissed(),
                   dismissed.needsTypographyRefreshOnDismiss {
                    viewModel?.applyTypographyChange()
                }
            }) { route in
                readerSheetContent(for: route)
            }
    }

    @ViewBuilder
    private var readerMediaCoversStage: some View {
        AnyView(readerLifecycleStage)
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
                viewModel?.cancelChapterLoading()
                viewModel?.cancelBatchCache()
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
