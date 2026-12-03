import SwiftData
import SwiftUI

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig

    let book: Book

    @State private var viewModel: ReaderViewModel?
    @State private var showHUD = false
    @State private var showTOC = false
    @State private var showBookmarks = false
    @State private var showSettings = false

    var body: some View {
        ZStack {
            settings.theme.backgroundColor.ignoresSafeArea()

            if let vm = viewModel {
                readerContent(vm: vm)
                    .overlay {
                        if vm.isLoading {
                            ProgressView()
                                .padding(18)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .overlay {
                        if let error = vm.errorMessage {
                            VStack(spacing: 12) {
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundStyle(settings.theme.textColor)
                                    .multilineTextAlignment(.center)
                                Button("重试") {
                                    Task { await vm.loadChapter(at: vm.currentChapterIndex) }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(24)
                        }
                    }

                if showHUD {
                    hudOverlay(vm: vm)
                        .transition(.opacity)
                }
            }
        }
        .statusBarHidden(!showHUD)
        .preferredColorScheme(settings.theme.isDark ? .dark : .light)
        .task {
            if viewModel == nil {
                let vm = ReaderViewModel(
                    book: book,
                    modelContext: modelContext,
                    settings: settings,
                    apiConfigSnapshot: apiConfig.snapshot
                )
                viewModel = vm
                await vm.loadInitialChapter()
            }
        }
        .sheet(isPresented: $showTOC) {
            if let vm = viewModel {
                ReaderTOCView(
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex
                ) { targetIndex in
                    showTOC = false
                    showHUD = false
                    Task { await vm.loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false) }
                }
            }
        }
        .sheet(isPresented: $showBookmarks) {
            if let vm = viewModel {
                ReaderBookmarksView(
                    bookmarks: book.sortedBookmarks,
                    onSelect: { bookmark in
                        showBookmarks = false
                        showHUD = false
                        Task { await vm.jumpToBookmark(bookmark) }
                    },
                    onDelete: { bookmark in
                        vm.deleteBookmark(bookmark)
                    }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet {
                viewModel?.applyTypographyChange()
            }
            .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private func readerContent(vm: ReaderViewModel) -> some View {
        if settings.pageTurnMode == .vertical {
            verticalScrollReader(vm: vm)
        } else {
            GeometryReader { geo in
                let safeSize = CGSize(
                    width: geo.size.width,
                    height: max(80, geo.size.height - geo.safeAreaInsets.top - geo.safeAreaInsets.bottom)
                )
                ReaderPageViewControllerRepresentable(
                    transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                    chapterTitle: vm.currentChapterTitle,
                    chapterProgressText: vm.chapterProgressText,
                    fullAttributedText: vm.fullAttributedText,
                    slices: vm.pageSlices,
                    currentPageIndex: vm.currentPageIndex,
                    config: settings.typographyConfig,
                    renderToken: vm.renderToken,
                    onPageChanged: { index in
                        vm.handlePageChanged(to: index)
                    },
                    onRequestNextChapter: {
                        Task { await vm.goToNextChapter() }
                    },
                    onRequestPreviousChapter: {
                        Task { await vm.goToPreviousChapter(jumpToLastPage: true) }
                    },
                    onToggleHUD: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showHUD.toggle()
                        }
                    }
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .id(settings.pageTurnMode)
                .onAppear {
                    vm.updateViewportSize(safeSize)
                }
                .onChange(of: safeSize) { _, newSize in
                    vm.updateViewportSize(newSize)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func verticalScrollReader(vm: ReaderViewModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(vm.currentChapterTitle)
                    .font(.system(size: settings.fontSize + 4, weight: .semibold))
                    .foregroundStyle(settings.theme.textColor)
                    .padding(.top, 16)

                ForEach(Array(vm.currentChapterText.components(separatedBy: "\n").enumerated()), id: \.offset) { _, para in
                    if !para.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("　　" + para)
                            .font(.system(size: settings.fontSize))
                            .lineSpacing(settings.lineSpacing)
                            .foregroundStyle(settings.theme.textColor)
                    }
                }

                HStack(spacing: 16) {
                    Button("上一章") {
                        Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.currentChapterIndex == 0)

                    Spacer()

                    Button("下一章") {
                        Task { await vm.goToNextChapter() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.currentChapterIndex + 1 >= vm.chapters.count)
                }
                .padding(.vertical, 28)
            }
            .padding(.horizontal, settings.horizontalMargin)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                showHUD.toggle()
            }
        }
    }

    private func hudOverlay(vm: ReaderViewModel) -> some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .padding(8)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(vm.currentChapterTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    vm.toggleBookmark()
                } label: {
                    Image(systemName: vm.isCurrentPositionBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.title3)
                        .padding(8)
                }
                .accessibilityLabel("添加或移除书签")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)

            Spacer()
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showHUD = false
                    }
                }

            // Bottom bar
            VStack(spacing: 14) {
                if vm.chapters.count > 1 {
                    HStack(spacing: 12) {
                        Button("上一章") {
                            Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                        }
                        .font(.caption)
                        .disabled(vm.currentChapterIndex == 0)

                        Slider(
                            value: Binding(
                                get: { Double(vm.currentChapterIndex) },
                                set: { newVal in
                                    let idx = Int(newVal.rounded())
                                    if idx != vm.currentChapterIndex {
                                        Task { await vm.loadChapter(at: idx) }
                                    }
                                }
                            ),
                            in: 0...Double(max(1, vm.chapters.count - 1)),
                            step: 1
                        )

                        Button("下一章") {
                            Task { await vm.goToNextChapter() }
                        }
                        .font(.caption)
                        .disabled(vm.currentChapterIndex + 1 >= vm.chapters.count)
                    }
                }

                HStack {
                    hudActionButton(title: "目录", icon: "list.bullet") {
                        showTOC = true
                    }
                    Spacer()
                    hudActionButton(title: "书签", icon: "bookmark") {
                        showBookmarks = true
                    }
                    Spacer()
                    hudActionButton(
                        title: settings.theme.isDark ? "日间" : "夜间",
                        icon: settings.theme.isDark ? "sun.max" : "moon"
                    ) {
                        settings.theme = settings.theme.isDark ? .paper : .dark
                        vm.applyTypographyChange()
                    }
                    Spacer()
                    hudActionButton(title: "排版", icon: "textformat.size") {
                        showSettings = true
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .background(.ultraThinMaterial)
        }
    }

    private func hudActionButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3)
                Text(title)
                    .font(.caption2)
            }
            .frame(minWidth: 52)
        }
        .buttonStyle(.plain)
    }
}
