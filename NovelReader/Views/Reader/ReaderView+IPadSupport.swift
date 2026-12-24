import SwiftUI

extension ReaderView {
    /// Non-blocking left-edge TOC drawer for iPad / wide-screen reading:
    /// lets readers browse chapters, bookmarks, and notes without covering prose with a modal sheet.
    @ViewBuilder
    func readerLeftTOCSidebar(vm: ReaderViewModel) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sidebar.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("目录与书签")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button {
                    withAnimation(AppMotion.snappy) {
                        showSidebarTOC = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 44, height: 44)
                        .background(palette.cardElevated, in: Circle())
                }
                .buttonStyle(.plain)
                .ipadHoverHighlight()
                .accessibilityLabel("关闭左侧目录栏")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.25)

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
                foreshadowingChapterIndices: appPrivacyLocked ? [] : ForeshadowingStore.shared.clueChapterIndices(for: book.id),
                onSelectBookmark: { bookmark in
                    guard !appPrivacyLocked, !vm.isPrivacyLocked,
                          book.bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
                    Task { await vm.jumpToBookmark(bookmark) }
                },
                onDeleteBookmark: { bookmark in
                    guard !appPrivacyLocked, !vm.isPrivacyLocked,
                          book.bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
                    vm.deleteBookmark(bookmark)
                },
                onSelectNote: { note in
                    guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                    Task { await vm.jumpToLocalNote(note) }
                },
                onDeleteNote: { note in
                    guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                    vm.deleteLocalNote(note)
                }
            ) { targetIndex in
                guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
                Task { await vm.loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false) }
            }
            .environment(\.appPrivacyLocked, appPrivacyLocked || vm.isPrivacyLocked)
        }
        .background(palette.cardSurface.opacity(0.96))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.cardBorder.opacity(0.65))
                .frame(width: 0.8)
        }
    }

    /// iPad external keyboard shortcuts with system ⌘-hold discoverability HUD.
    @ViewBuilder
    func readerIPadKeyboardShortcuts(vm: ReaderViewModel) -> some View {
        Group {
            Button("显示或隐藏目录") {
                if horizontalSizeClass == .regular {
                    withAnimation(AppMotion.snappy) { showSidebarTOC.toggle() }
                } else {
                    sheetRouter.present(.toc)
                }
            }
            .keyboardShortcut("l", modifiers: .command)

            Button("显示或隐藏伴读侧栏") {
                withAnimation(AppMotion.snappy) {
                    showSplitCompanionSidebar.toggle()
                    if horizontalSizeClass == .regular {
                        settings.readerCompanionSidebarRememberOpen = showSplitCompanionSidebar
                    }
                }
            }
            .keyboardShortcut("b", modifiers: .command)

            Button("阅读排版设置") {
                if horizontalSizeClass == .regular {
                    showSettingsPopover.toggle()
                } else {
                    sheetRouter.present(.settings)
                }
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("书内全文搜索") {
                showHUD = false
                sheetRouter.present(.inBookSearch)
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("增大阅读字号") {
                let next = min(36, settings.fontSize + 1)
                settings.fontSize = next
                vm.applyTypographyChange()
                showQuickToast("字号 \(Int(next))")
            }
            .keyboardShortcut("=", modifiers: .command)

            Button("减小阅读字号") {
                let next = max(12, settings.fontSize - 1)
                settings.fontSize = next
                vm.applyTypographyChange()
                showQuickToast("字号 \(Int(next))")
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("关闭浮层或退出阅读") {
                if showSettingsPopover {
                    showSettingsPopover = false
                } else if showSidebarTOC {
                    withAnimation(AppMotion.snappy) { showSidebarTOC = false }
                } else if showHUD {
                    dismissAllReaderOverlays()
                } else if !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    closeReader()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0.001)
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
