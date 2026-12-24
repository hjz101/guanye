import SwiftData
import SwiftUI
import UIKit

// MARK: - Environment Hook for Unified Bookshelf Long-Press Sheet

private struct PresentBookActionSheetKey: EnvironmentKey {
    static let defaultValue: (@MainActor (Book) -> Void)? = nil
}

extension EnvironmentValues {
    var presentBookActionSheet: (@MainActor (Book) -> Void)? {
        get { self[PresentBookActionSheetKey.self] }
        set { self[PresentBookActionSheetKey.self] = newValue }
    }
}

/// Replaces tall system `.contextMenu` lists inside `BookshelfView` with the custom Liquid Glass
/// bottom action sheet while preserving scroll gestures, tap-to-open, and fallback context menus
/// when rendered outside the bookshelf hierarchy.
struct BookshelfBookLongPressModifier<FallbackMenu: View>: ViewModifier {
    @Environment(\.presentBookActionSheet) private var presentBookActionSheet

    let book: Book
    @ViewBuilder let fallbackMenu: () -> FallbackMenu

    func body(content: Content) -> some View {
        if let presentBookActionSheet {
            content
                .highPriorityGesture(
                    LongPressGesture(minimumDuration: 0.36)
                        .onEnded { _ in
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
                            presentBookActionSheet(book)
                        }
                )
        } else {
            content.contextMenu {
                fallbackMenu()
            }
        }
    }
}

extension View {
    func bookshelfBookLongPress<FallbackMenu: View>(
        for book: Book,
        @ViewBuilder fallbackContextMenu: @escaping () -> FallbackMenu
    ) -> some View {
        modifier(BookshelfBookLongPressModifier(book: book, fallbackMenu: fallbackContextMenu))
    }
}

// MARK: - Native iOS 27 Liquid Glass Book Long-Press Action Sheet

struct BookLongPressActionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let allBooks: [Book]
    let onEditGroup: () -> Void
    let onOpenSourceSwitch: () -> Void
    let onOpenCoverStudio: () -> Void
    let onOpenCompletionCard: () -> Void
    let onExportTXT: () -> Void
    let onOpenDeluxeEPUBExport: () -> Void
    let onOpenTOCRepair: () -> Void
    let onOpenCrossMediaLink: () -> Void
    let onJumpToCrossMediaPartner: (Book) -> Void
    let onOpenOfflineDownloads: () -> Void
    let onHideToPrivateShelf: () -> Void
    let onDeleteBook: () -> Void

    @State private var showStarPicker = false
    @State private var showThemePicker = false
    @State private var showExportOptions = false
    @State private var showCacheDrawer = false
    @State private var showDeleteConfirm = false
    @State private var isRefreshingTOC = false
    @State private var statusFeedback: String?
    @State private var statusIsError = false
    @State private var reviewMetaRevision = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var isOnlineBook: Bool {
        book.sourceType.isLegadoBacked || book.sourceType == .customAPI
    }

    private var isNovel: Bool {
        book.resolvedMediaCategory == .novel
    }

    private var currentRating: Int {
        _ = reviewMetaRevision
        return BookReviewMetaStore.shared.meta(for: book.id).starRating
    }

    @State private var cachedChapterCount: Int = 0

    private var activeDownloadCount: Int {
        OfflineDownloadManager.shared.tasks.filter {
            $0.bookID == book.id && ($0.state == .queued || $0.state.isRunning)
        }.count
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 11) {
                topBookIdentityCard

                if let statusFeedback {
                    feedbackBanner(statusFeedback, isError: statusIsError)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if isNovel {
                    readingStatusPillStrip
                }

                if showStarPicker && isNovel {
                    inlineStarRatingStrip
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }

                actionGridCard

                if showThemePicker && isNovel {
                    inlineThemeBindingStrip
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }

                if showExportOptions && isNovel {
                    inlineExportOptionsRow
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }

                secondaryRowsSection
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 22)
        }
        .animation(AppMotion.snappy, value: showStarPicker)
        .animation(AppMotion.snappy, value: showThemePicker)
        .animation(AppMotion.snappy, value: showExportOptions)
        .animation(AppMotion.snappy, value: showCacheDrawer)
        .animation(AppMotion.snappy, value: statusFeedback)
        .groupedStudyCanvas(palette)
        .task(id: book.id) {
            let bookID = book.id
            let descriptor = FetchDescriptor<Chapter>(
                predicate: #Predicate<Chapter> {
                    $0.book?.id == bookID && $0.cachedContent != nil && $0.cachedContent != ""
                }
            )
            cachedChapterCount = (try? modelContext.fetchCount(descriptor)) ?? 0
        }
        .presentationDetents([.fraction(0.74), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .confirmationDialog(
            "确定将《\(book.title)》移出书架？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("移出书架", role: .destructive) {
                dismiss()
                onDeleteBook()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本地缓存章节与阅读进度将一并移除。")
        }
    }

    // MARK: - 1. Top Book Identity Card

    private var topBookIdentityCard: some View {
        HStack(spacing: 13) {
            HardcoverBookView(
                book: book,
                showBellyBand: false,
                cornerRadius: 8,
                showShadow: true,
                progressStyle: .none,
                palette: palette
            )
            .frame(width: 48, height: 66)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(book.title)
                        .font(.appTitle(size: 17, weight: .bold, palette: palette))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)

                    if book.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                }

                Text(bookSubtitleText)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                HStack(spacing: 7) {
                    Label(
                        book.shelfGroup.isEmpty ? "默认（无分组）" : book.shelfGroup,
                        systemImage: "folder"
                    )
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)

                    if currentRating > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.accent)
                            Text("\(currentRating).0")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }

                    if isOnlineBook && book.autoUpdateDisabled {
                        Text("已关闭更新")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.cardElevated, in: Capsule())
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    private var bookSubtitleText: String {
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        let authorLabel = author.isEmpty ? book.sourceType.displayName : author
        let unit = book.resolvedMediaCategory.unitLabel
        if book.totalChapters > 0 {
            let current = min(book.currentChapterIndex + 1, book.totalChapters)
            return "\(authorLabel) · 第 \(current)/\(book.totalChapters) \(unit)"
        }
        return authorLabel
    }

    private func feedbackBanner(_ message: String, isError: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isError ? Color.orange : palette.accent)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder((isError ? Color.orange : palette.accent).opacity(0.35), lineWidth: 0.8)
        )
    }

    // MARK: - 2. Reading Status & Star Rating Pill Strip

    private var readingStatusPillStrip: some View {
        HStack(spacing: 0) {
            statusSegmentButton(title: "在读", icon: "book.fill", status: .reading)
            verticalHairline
            statusSegmentButton(title: "想读", icon: "bookmark", status: .wantToRead)
            verticalHairline
            statusSegmentButton(title: "已读", icon: "checkmark.circle", status: .finished)
            verticalHairline
            statusSegmentButton(title: "养肥", icon: "hourglass", status: .fattening)
            verticalHairline
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                showStarPicker.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: currentRating > 0 ? "star.fill" : "star")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(currentRating > 0 ? "\(currentRating)星" : "打星")
                        .font(.caption.weight(showStarPicker || currentRating > 0 ? .semibold : .medium))
                }
                .foregroundStyle(showStarPicker || currentRating > 0 ? palette.accent : palette.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    private func statusSegmentButton(title: String, icon: String, status: BookReadingStatus) -> some View {
        let selected = (book.readingStatus == status)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
            book.readingStatus = status
            if status == .fattening && book.fattenTargetChapters == nil {
                book.fattenTargetChapters = 30
            }
            try? modelContext.save()
            showFeedback("已标记为「\(status.displayName)」")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.caption.weight(selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(palette.cardBorder)
            .frame(width: 0.7, height: 16)
    }

    private var inlineStarRatingStrip: some View {
        HStack(spacing: 8) {
            Text("本书评分")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Spacer()

            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                        BookReviewMetaStore.shared.setRating(star, for: book.id)
                        reviewMetaRevision &+= 1
                        showFeedback("已为《\(book.title)》评为 \(star) 星")
                    } label: {
                        Image(systemName: star <= currentRating ? "star.fill" : "star")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(star <= currentRating ? palette.accent : palette.inkMuted)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                }
            }

            if currentRating > 0 {
                Button("清除") {
                    BookReviewMetaStore.shared.setRating(0, for: book.id)
                    reviewMetaRevision &+= 1
                    showFeedback("已清除本书评分")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.inkMuted)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    // MARK: - 3. 2-Row Colorful Circular Icon Grid

    private struct QuickOrbItem: Identifiable {
        let id: String
        let title: String
        let systemImage: String
        let tint: Color
        let isBusy: Bool
        let isHighlighted: Bool
        let isDestructive: Bool
        let action: () -> Void
    }

    private var gridItems: [QuickOrbItem] {
        var items: [QuickOrbItem] = []

        items.append(QuickOrbItem(
            id: "pin",
            title: book.isPinned ? "取消置顶" : "置顶",
            systemImage: book.isPinned ? "pin.slash.fill" : "pin.fill",
            tint: .orange,
            isBusy: false,
            isHighlighted: book.isPinned,
            isDestructive: false
        ) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
            book.isPinned.toggle()
            try? modelContext.save()
            showFeedback(book.isPinned ? "已置顶《\(book.title)》" : "已取消置顶")
        })

        items.append(QuickOrbItem(
            id: "group",
            title: "分组",
            systemImage: "folder.fill",
            tint: .blue,
            isBusy: false,
            isHighlighted: !book.shelfGroup.isEmpty,
            isDestructive: false
        ) {
            dismiss()
            onEditGroup()
        })

        if isOnlineBook {
            items.append(QuickOrbItem(
                id: "sourceSwitch",
                title: "换源",
                systemImage: "arrow.triangle.2.circlepath",
                tint: .purple,
                isBusy: false,
                isHighlighted: false,
                isDestructive: false
            ) {
                onOpenSourceSwitch()
            })
        } else if book.sourceType == .localTXT {
            items.append(QuickOrbItem(
                id: "tocRepair",
                title: "修复目录",
                systemImage: "wrench.and.screwdriver.fill",
                tint: .purple,
                isBusy: false,
                isHighlighted: false,
                isDestructive: false
            ) {
                onOpenTOCRepair()
            })
        }

        items.append(QuickOrbItem(
            id: "cover",
            title: "换封面",
            systemImage: "photo.on.rectangle.angled",
            tint: .indigo,
            isBusy: false,
            isHighlighted: false,
            isDestructive: false
        ) {
            onOpenCoverStudio()
        })

        if isNovel {
            items.append(QuickOrbItem(
                id: "theme",
                title: "专属主题",
                systemImage: "paintpalette.fill",
                tint: .pink,
                isBusy: false,
                isHighlighted: themeManager.boundThemePackID(for: book.id) != nil || showThemePicker,
                isDestructive: false
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                showThemePicker.toggle()
                if showThemePicker { showExportOptions = false }
            })
        }

        if isOnlineBook {
            items.append(QuickOrbItem(
                id: "refreshTOC",
                title: isRefreshingTOC ? "刷新中" : "刷新目录",
                systemImage: "arrow.clockwise",
                tint: .green,
                isBusy: isRefreshingTOC,
                isHighlighted: false,
                isDestructive: false
            ) {
                Task { await refreshSingleBookTOC() }
            })

            items.append(QuickOrbItem(
                id: "toggleUpdate",
                title: book.autoUpdateDisabled ? "开启更新" : "关闭更新",
                systemImage: book.autoUpdateDisabled ? "bell.fill" : "bell.slash.fill",
                tint: .orange,
                isBusy: false,
                isHighlighted: book.autoUpdateDisabled,
                isDestructive: false
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                book.autoUpdateDisabled.toggle()
                try? modelContext.save()
                showFeedback(book.autoUpdateDisabled ? "已关闭《\(book.title)》自动追更检查" : "已恢复《\(book.title)》自动追更检查")
            })
        }

        if isNovel {
            items.append(QuickOrbItem(
                id: "card",
                title: "纪念卡",
                systemImage: "bookmark.circle.fill",
                tint: .mint,
                isBusy: false,
                isHighlighted: false,
                isDestructive: false
            ) {
                onOpenCompletionCard()
            })

            items.append(QuickOrbItem(
                id: "export",
                title: "导出书籍",
                systemImage: "square.and.arrow.up",
                tint: .teal,
                isBusy: false,
                isHighlighted: showExportOptions,
                isDestructive: false
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                showExportOptions.toggle()
                if showExportOptions { showThemePicker = false }
            })
        }

        items.append(QuickOrbItem(
            id: "delete",
            title: "移出书架",
            systemImage: "trash.fill",
            tint: .red,
            isBusy: false,
            isHighlighted: false,
            isDestructive: true
        ) {
            showDeleteConfirm = true
        })

        return items
    }

    private var actionGridCard: some View {
        let items = gridItems
        let columnCount = items.count >= 9 ? 5 : 4
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: columnCount)

        return LazyVGrid(columns: columns, spacing: 14) {
            ForEach(items) { item in
                Button {
                    item.action()
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(item.tint.opacity(isDark ? (item.isHighlighted ? 0.30 : 0.20) : (item.isHighlighted ? 0.22 : 0.12)))
                                .frame(width: 44, height: 44)
                            if item.isHighlighted {
                                Circle()
                                    .strokeBorder(item.tint.opacity(0.65), lineWidth: 1.2)
                                    .frame(width: 44, height: 44)
                            }
                            if item.isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(item.tint)
                            } else {
                                Image(systemName: item.systemImage)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(item.tint)
                            }
                        }
                        Text(item.title)
                            .font(.system(size: 11, weight: item.isHighlighted ? .semibold : .medium))
                            .foregroundStyle(item.isDestructive ? Color.red : palette.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(item.isBusy)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    private var inlineThemeBindingStrip: some View {
        let boundID = themeManager.boundThemePackID(for: book.id)
        return VStack(alignment: .leading, spacing: 8) {
            Text("选择本书专属主题")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    themeOptionPill(title: "跟随全局主题", selected: boundID == nil) {
                        themeManager.bindTheme(nil, for: book.id)
                        showFeedback("已恢复跟随全局主题")
                    }
                    ForEach(themeManager.allPacks) { pack in
                        themeOptionPill(title: pack.name, selected: boundID == pack.id) {
                            themeManager.bindTheme(pack.id, for: book.id)
                            showFeedback("已绑定专属主题「\(pack.name)」")
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    private func themeOptionPill(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
            action()
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(selected ? palette.accent : palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var inlineExportOptionsRow: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
                onExportTXT()
            } label: {
                Label("导出标准 TXT", systemImage: "doc.plaintext")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                onOpenDeluxeEPUBExport()
            } label: {
                Label("导出精装 EPUB", systemImage: "book.closed.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    // MARK: - 4. Secondary List Rows (缓存 / 恢复书封 / 看听接力 / 藏书暗格)

    private var secondaryRowsSection: some View {
        VStack(spacing: 9) {
            if isOnlineBook {
                VStack(spacing: 0) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                        showCacheDrawer.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Color.blue)
                            Text("缓存")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text(cacheTrailingLabel)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(activeDownloadCount > 0 ? palette.accent : palette.inkMuted)
                            Image(systemName: showCacheDrawer ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showCacheDrawer {
                        Divider().opacity(0.28).padding(.horizontal, 12)
                        HStack(spacing: 8) {
                            cacheActionPill(title: "后 50 章", icon: "arrow.down.to.line", accent: true) {
                                enqueueChapterCache(limit: 50)
                            }
                            cacheActionPill(title: "缓存全部", icon: "square.and.arrow.down.on.square", accent: false) {
                                enqueueChapterCache(limit: nil)
                            }
                            cacheActionPill(title: "下载中心", icon: "list.bullet.rectangle", accent: false) {
                                onOpenOfflineDownloads()
                            }
                            cacheActionPill(title: "清缓存", icon: "trash", accent: false, destructive: true) {
                                clearBookCache()
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                    }
                }
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                )
            }

            if book.coverLocalPath != nil {
                secondaryActionRow(
                    icon: "arrow.uturn.backward.circle.fill",
                    iconColor: .orange,
                    title: "恢复默认精装书封",
                    trailing: nil
                ) {
                    BookCoverStudioService.clearCustomCover(for: book, modelContext: modelContext)
                    showFeedback("已恢复默认精装书封")
                }
            }

            if !book.isMangaBook && !book.isVideoBook {
                if let info = CrossMediaLinkStore.shared.partnerInfo(for: book.id),
                   let partner = allBooks.first(where: { $0.id == info.partnerID }) {
                    secondaryActionRow(
                        icon: info.isPartnerAudio ? "headphones.circle.fill" : "book.circle.fill",
                        iconColor: palette.accent,
                        title: info.isPartnerAudio ? "无缝接力去听书" : "无缝接力看文字",
                        trailing: "《\(partner.title)》"
                    ) {
                        dismiss()
                        onJumpToCrossMediaPartner(partner)
                    }
                }

                secondaryActionRow(
                    icon: "arrow.triangle.2.circlepath.circle.fill",
                    iconColor: .blue,
                    title: CrossMediaLinkStore.shared.link(for: book.id) != nil ? "管理看听接力绑定" : "绑定看听无缝接力",
                    trailing: CrossMediaLinkStore.shared.link(for: book.id) != nil ? "已绑定" : "未绑定"
                ) {
                    onOpenCrossMediaLink()
                }
            }

            secondaryActionRow(
                icon: "lock.shield.fill",
                iconColor: .purple,
                title: "移入藏书暗格（私密隐藏）",
                trailing: nil
            ) {
                dismiss()
                onHideToPrivateShelf()
            }
        }
    }

    private var cacheTrailingLabel: String {
        if activeDownloadCount > 0 {
            return "下载队列中 \(activeDownloadCount) 章"
        }
        let total = max(book.totalChapters, cachedChapterCount)
        let unit = book.resolvedMediaCategory.unitLabel
        return total > 0 ? "已缓存 \(cachedChapterCount)/\(total) \(unit)" : "选择缓存"
    }

    private func cacheActionPill(
        title: String,
        icon: String,
        accent: Bool,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(destructive ? Color.red : (accent ? palette.primaryButtonFg : palette.inkPrimary))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                destructive
                    ? Color.red.opacity(isDark ? 0.20 : 0.10)
                    : (accent ? palette.accent : palette.cardElevated),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private func secondaryActionRow(
        icon: String,
        iconColor: Color,
        title: String,
        trailing: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(iconColor)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions: Refresh TOC / Batch Cache / Clear Cache

    private func showFeedback(_ message: String, isError: Bool = false) {
        statusIsError = isError
        statusFeedback = message
    }

    private func refreshSingleBookTOC() async {
        guard !isRefreshingTOC else { return }
        guard !appPrivacyLocked, !OfflineDownloadManager.shared.isPrivacyLocked else {
            showFeedback("隐私锁已开启，暂无法刷新目录", isError: true)
            return
        }
        let sources = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        guard let provider = BookshelfUpdateCoordinator.provider(for: book, sources: sources, api: apiConfig.snapshot) else {
            showFeedback("未找到对应可用书源，请先检查或换源", isError: true)
            return
        }

        isRefreshingTOC = true
        defer { isRefreshingTOC = false }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched = try await provider.fetchChapters(for: descriptor)
            guard !Task.isCancelled else { return }
            guard !fetched.isEmpty, fetched.allSatisfy({ $0.index >= 0 }) else {
                showFeedback("书源返回空目录，建议尝试换源", isError: true)
                return
            }
            let added = book.mergeOnlineDirectory(fetched, in: modelContext, discoveredAt: .now)
            if added > 0 {
                UpdateCadenceStore.shared.recordUpdate(
                    bookID: book.id,
                    bookTitle: book.title,
                    addedChapters: added,
                    at: .now
                )
                FattenGoalAlertManager.shared.evaluateAfterUpdate(book: book)
            }
            try? modelContext.save()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let unit = book.resolvedMediaCategory.unitLabel
            showFeedback(added > 0 ? "目录已刷新 · 新增 \(added) \(unit)（共 \(book.totalChapters) \(unit)）" : "目录已是最新（共 \(book.totalChapters) \(unit)）")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showFeedback("刷新目录失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func enqueueChapterCache(limit: Int?) {
        let sorted = book.sortedChapters
        guard !sorted.isEmpty else {
            showFeedback("目录为空，请先点击「刷新目录」", isError: true)
            return
        }
        let startPos = max(0, min(book.currentChapterIndex, sorted.count - 1))
        var pendingPositions: [Int] = []
        for pos in startPos..<sorted.count {
            let ch = sorted[pos]
            let isCached = !(ch.cachedContent?.isEmpty ?? true)
            if !isCached {
                pendingPositions.append(pos)
                if let limit, pendingPositions.count >= limit { break }
            }
        }
        if pendingPositions.isEmpty && startPos > 0 {
            for pos in 0..<startPos {
                let ch = sorted[pos]
                let isCached = !(ch.cachedContent?.isEmpty ?? true)
                if !isCached {
                    pendingPositions.append(pos)
                    if let limit, pendingPositions.count >= limit { break }
                }
            }
        }
        guard !pendingPositions.isEmpty else {
            showFeedback("本书全部章节均已离线缓存")
            return
        }
        let tasks = OfflineDownloadTask.chapterTasks(for: book, positions: pendingPositions)
        OfflineDownloadManager.shared.enqueue(tasks)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let unit = book.resolvedMediaCategory.unitLabel
        showFeedback("已加入 \(tasks.count) \(unit)到离线下载队列")
    }

    private func clearBookCache() {
        do {
            let audioProtected = try BookCacheStorage.clear(book: book, context: modelContext)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showFeedback(audioProtected
                ? "已清除文字缓存（当前正在播放的有声音频已保留）"
                : "已清除《\(book.title)》的本地章节缓存")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showFeedback("清除缓存失败：\(error.localizedDescription)", isError: true)
        }
    }
}
