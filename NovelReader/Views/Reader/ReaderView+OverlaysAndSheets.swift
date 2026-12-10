import SwiftUI

extension ReaderView {
    @ViewBuilder
    func readerOverlayStack(vm: ReaderViewModel) -> some View {
        Group {

                if (showSettings && !showHUD) || selectedParagraph != nil || selectedText != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            dismissAllReaderOverlays()
                        }
                }

                if let selected = selectedText {
                    textSelectionDock(selection: selected)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let para = selectedParagraph {
                    paragraphActionDock(para: para, vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showHUD {
                    hudOverlay(vm: vm)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else if ttsPlayer.isActive {
                    VStack {
                        Spacer()
                        TTSMiniPlayerBar(
                            player: ttsPlayer,
                            onExpand: {
                                showAudioPlayer = true
                            },
                            onClose: {
                                ttsPlayer.stop()
                                syncVolumeMonitor(vm: vm)
                            }
                        )
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if isAutoPaging {
                    VStack {
                        Spacer()
                        HStack(spacing: 4) {
                            Button {
                                adjustAutoPageInterval(by: -1, vm: vm)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(settings.autoPageIntervalSeconds <= 2 ? palette.inkMuted : palette.inkPrimary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .disabled(settings.autoPageIntervalSeconds <= 2)
                            .buttonStyle(.plain)
                            .accessibilityLabel("加快自动翻页")

                            Text(isAutoPagePaused ? "已暂停 · \(Int(settings.autoPageIntervalSeconds))s" : "\(Int(settings.autoPageIntervalSeconds))s/页")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(minWidth: 56)

                            Button {
                                adjustAutoPageInterval(by: 1, vm: vm)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(settings.autoPageIntervalSeconds >= 30 ? palette.inkMuted : palette.inkPrimary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .disabled(settings.autoPageIntervalSeconds >= 30)
                            .buttonStyle(.plain)
                            .accessibilityLabel("减慢自动翻页")

                            Divider()
                                .frame(height: 18)
                                .opacity(0.28)

                            Button {
                                toggleAutoPagePause(vm: vm)
                            } label: {
                                Image(systemName: isAutoPagePaused ? "play.fill" : "pause.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isAutoPagePaused ? "继续自动翻页" : "暂停自动翻页")

                            Button {
                                stopAutoPaging()
                            } label: {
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
        }
        .animation(AppMotion.snappy, value: showHUD)
        .animation(AppMotion.snappy, value: isAutoPaging)
        .animation(AppMotion.snappy, value: isAutoPagePaused)
        .animation(AppMotion.snappy, value: quickToast)
        .animation(AppMotion.snappy, value: brightnessHUDValue != nil)
        .animation(AppMotion.snappy, value: selectedText != nil)
        .animation(AppMotion.snappy, value: selectedParagraph != nil)
        .animation(AppMotion.snappy, value: ttsPlayer.isActive)
    }

    var readerRootStage: some View {
        readerMediaCoversStage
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
        .sheet(isPresented: $showSourceSwitch) {
            if let vm = viewModel {
                SourceSwitchSheet(
                    book: book,
                    currentChapterTitle: vm.currentChapterTitle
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
                onCancelBatchCache: { viewModel?.cancelBatchCache() }
            ) {
                viewModel?.applyTypographyChange()
            }
            .presentationDetents([.height(422), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .height(422)))
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .sheet(item: $activeCommentSelection) { selection in
            if let vm = viewModel {
                ChapterCommentsSheet(
                    chapterTitle: vm.currentChapterTitle,
                    anchorID: selection.anchor.id,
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
        readerLifecycleStage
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
        .sheet(isPresented: $showHighlightRules, onDismiss: {
            viewModel?.applyTypographyChange()
        }) {
            HighlightRulesView(currentBookTitle: book.title, isSheet: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
