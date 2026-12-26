import SwiftData
import SwiftUI
import UIKit

/// Archival wooden-plank bookshelf layout ("实木书架"):
/// 1. Top "接着读" hero shelf with up to 11 standing book spines (varying natural heights,
///    rightmost book leaning gracefully, resting on a 3D plank with a hanging ribbon tag `1`)
///    and a tappable current/latest-chapter summary strip underneath.
/// 2. Bottom "全部书籍 · N 本" section with circular Liquid Glass refresh/filter buttons and
///    a 4-column cover grid where every row rests on its own numbered wooden shelf plank.
struct BookshelfWoodenPlankView<BookMenu: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var containerWidth: CGFloat = 390
    let isBatchEditing: Bool
    let selectedBookIDs: Set<UUID>
    let isRefreshingUpdates: Bool
    let availableGroups: [String]
    let selectedGroup: String
    let selectedMediaFilter: BookMediaCategory?
    let shelfSortOrder: ShelfSortOrder
    let onSelectGroup: (String) -> Void
    let onSelectMediaFilter: (BookMediaCategory?) -> Void
    let onSelectSortOrder: (ShelfSortOrder) -> Void
    let onRefreshUpdates: () -> Void
    let onToggleSelection: (Book) -> Void
    let onOpenBook: (Book, String) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> BookMenu

    @State private var selectedSpineBookID: UUID?

    private var columnCount: Int {
        AdaptiveLayoutMetrics.woodenPlankColumns(for: containerWidth)
    }

    private func computeStandingShelfBooks() -> [Book] {
        let limit = AdaptiveLayoutMetrics.woodenPlankStandingSpineLimit(for: containerWidth)
        let recent = Array(books.sorted { $0.lastReadAt > $1.lastReadAt }.prefix(limit))
        guard recent.count > 1 else { return recent }
        let newest = recent[0]
        let others = Array(recent.dropFirst().reversed())
        return others + [newest]
    }

    private func resolveFeaturedBook(from shelf: [Book]) -> Book? {
        if let selectedSpineBookID, let match = shelf.first(where: { $0.id == selectedSpineBookID }) {
            return match
        }
        return shelf.last ?? books.first
    }

    private var gridRows: [[Book]] {
        Self.chunkIntoRows(books, columns: columnCount)
    }

    var body: some View {
        let shelf = isBatchEditing ? [] : computeStandingShelfBooks()
        let featured = resolveFeaturedBook(from: shelf)
        return AnyView(
            LazyVStack(alignment: .leading, spacing: 18) {
                if !isBatchEditing, !shelf.isEmpty {
                    standingSpinesHeroSection(shelf: shelf, featured: featured)
                }

                allBooksHeaderRow

                if gridRows.isEmpty {
                    emptyHintView
                } else {
                    ForEach(Array(gridRows.enumerated()), id: \.offset) { rowIndex, rowBooks in
                        PlankGridRowView(
                            rowIndex: rowIndex,
                            rowBooks: rowBooks,
                            columns: columnCount,
                            palette: palette,
                            colorScheme: colorScheme,
                            shelfNamespace: shelfNamespace,
                            isBatchEditing: isBatchEditing,
                            selectedBookIDs: selectedBookIDs,
                            onToggleSelection: onToggleSelection,
                            onOpenBook: onOpenBook,
                            contextMenuBuilder: contextMenuBuilder
                        )
                    }
                }
            }
        )
    }

    // MARK: - Top "接着读" Standing Book Spines Hero

    private func standingSpinesHeroSection(shelf: [Book], featured: Book?) -> some View {
        let activeID = featured?.id

        return VStack(alignment: .leading, spacing: 10) {
            Text("接着读")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 2.5) {
                        ForEach(Array(shelf.enumerated()), id: \.element.id) { idx, book in
                            let isRightmost = (idx == shelf.count - 1 && shelf.count > 1)
                            let isSelected = (book.id == activeID)
                            let metrics = Self.spineMetrics(for: book.id, index: idx, isLeaning: isRightmost)

                            StandingSpineTile(
                                book: book,
                                width: metrics.width,
                                height: metrics.height,
                                tiltDegrees: isRightmost ? -9.5 : 0,
                                isSelected: isSelected,
                                palette: palette
                            )
                            .padding(.leading, isRightmost ? 8 : 0)
                            .padding(.trailing, isRightmost ? 10 : 0)
                            .offset(y: isSelected && !isRightmost ? -6 : 0)
                            .animation(AppMotion.snappy, value: activeID)
                            .matchedTransitionSource(id: "plank-spine-\(book.id)", in: shelfNamespace)
                            .bookTransitionAnchor(
                                sourceID: "plank-spine-\(book.id)",
                                bookID: book.id,
                                landingStyle: .standingSpine
                            )
                            .ipadHoverLift()
                            .onTapGesture {
                                if isSelected {
                                    onOpenBook(book, "plank-spine-\(book.id)")
                                } else {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                                    withAnimation(AppMotion.snappy) {
                                        selectedSpineBookID = book.id
                                    }
                                }
                            }
                            .bookshelfBookLongPress(for: book) {
                                contextMenuBuilder(book)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .containerRelativeFrame(.horizontal, alignment: .center) { length, _ in length }
                }

                WoodenShelfPlankBar(
                    palette: palette,
                    colorScheme: colorScheme,
                    ribbonNumber: 1,
                    plankHeight: 11,
                    ribbonSize: CGSize(width: 24, height: 34)
                )
            }

            if let featured {
                Divider()
                    .opacity(0.45)
                    .padding(.top, 14)

                FeaturedSpineInfoRow(
                    book: featured,
                    palette: palette,
                    onTap: {
                        onOpenBook(featured, "plank-spine-\(featured.id)")
                    }
                )
            }
        }
    }

    // MARK: - "全部书籍 · N 本" Header + Circular Action Orbs

    private var allBooksHeaderRow: some View {
        HStack(spacing: 10) {
            Text("全部书籍 · \(books.count) 本")
                .font(.headline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(palette.inkPrimary)

            Spacer(minLength: 8)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                onRefreshUpdates()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isRefreshingUpdates ? palette.accent : palette.inkPrimary)
                    .rotationEffect(.degrees(isRefreshingUpdates ? 360 : 0))
                    .animation(
                        isRefreshingUpdates
                            ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                            : .default,
                        value: isRefreshingUpdates
                    )
                    .frame(width: 44, height: 44)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("检查书籍更新")

            Menu {
                Section("排序方式") {
                    ForEach(ShelfSortOrder.allCases) { order in
                        Button {
                            onSelectSortOrder(order)
                        } label: {
                            if shelfSortOrder == order {
                                Label(order.displayName, systemImage: "checkmark")
                            } else {
                                Text(order.displayName)
                            }
                        }
                    }
                }

                Section("分组筛选") {
                    ForEach(availableGroups, id: \.self) { group in
                        Button {
                            onSelectGroup(group)
                        } label: {
                            if selectedGroup == group {
                                Label(group, systemImage: "checkmark")
                            } else {
                                Text(group)
                            }
                        }
                    }
                }

                Section("媒介类型") {
                    Button {
                        onSelectMediaFilter(nil)
                    } label: {
                        if selectedMediaFilter == nil {
                            Label("全部类型", systemImage: "checkmark")
                        } else {
                            Text("全部类型")
                        }
                    }
                    ForEach(BookMediaCategory.allCases) { category in
                        Button {
                            onSelectMediaFilter(category)
                        } label: {
                            if selectedMediaFilter == category {
                                Label(category.label, systemImage: "checkmark")
                            } else {
                                Text(category.label)
                            }
                        }
                    }
                }
            } label: {
                let hasFilter = (selectedGroup != "全部" || selectedMediaFilter != nil)
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(hasFilter ? palette.accent : palette.inkPrimary)
                    .frame(width: 44, height: 44)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .accessibilityLabel("筛选与排序书架")
        }
        .padding(.top, 2)
    }

    private var emptyHintView: some View {
        Text("当前筛选条件下暂无藏书")
            .font(.subheadline)
            .foregroundStyle(palette.inkMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
    }

    // MARK: - Deterministic Layout Helpers

    struct SpineMetrics: Equatable, Sendable {
        let width: CGFloat
        let height: CGFloat
    }

    /// Deterministic organic book spine height/width so standing books form a natural skyline
    /// without jittering across redraws.
    nonisolated static func spineMetrics(for bookID: UUID, index: Int, isLeaning: Bool) -> SpineMetrics {
        var hash: UInt64 = 14695981039346656037
        for byte in bookID.uuidString.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let heightPresets: [CGFloat] = [120, 146, 168, 152, 182, 138, 162, 144, 174, 134, 156]
        let widthPresets: [CGFloat] = [27, 29, 31, 28, 30, 32, 28, 29]
        let hIdx = Int((hash &+ UInt64(index * 3)) % UInt64(heightPresets.count))
        let wIdx = Int((hash >> 11) % UInt64(widthPresets.count))
        let baseHeight = isLeaning ? min(heightPresets[hIdx], 138) : heightPresets[hIdx]
        return SpineMetrics(width: widthPresets[wIdx], height: baseHeight)
    }

    nonisolated static func chunkIntoRows<T>(_ items: [T], columns: Int) -> [[T]] {
        let col = max(1, columns)
        guard !items.isEmpty else { return [] }
        return stride(from: 0, to: items.count, by: col).map { start in
            Array(items[start..<min(start + col, items.count)])
        }
    }
}

// MARK: - Standing Vertical Book Spine

private struct StandingSpineTile: View {
    let book: Book
    let width: CGFloat
    let height: CGFloat
    let tiltDegrees: Double
    let isSelected: Bool
    let palette: AppSkinPalette

    private var verticalTitle: String {
        let trimmed = book.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let maxChars = height >= 160 ? 9 : (height >= 140 ? 7 : 6)
        let chars = Array(trimmed)
        if chars.count > maxChars {
            return chars.prefix(maxChars - 1).map(String.init).joined(separator: "\n") + "\n…"
        }
        return chars.map(String.init).joined(separator: "\n")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            // Cover texture cropped to spine proportion
            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 4, showShadow: false, palette: palette)
                .frame(width: width * 2.4, height: height)
                .frame(width: width, height: height)
                .clipped()

            // Realistic cylindrical 3D spine lighting (left highlight + right edge shadow)
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.32), location: 0.0),
                    .init(color: Color.white.opacity(0.08), location: 0.18),
                    .init(color: Color.clear, location: 0.45),
                    .init(color: Color.black.opacity(0.28), location: 0.88),
                    .init(color: Color.black.opacity(0.45), location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Subtle vertical reading plate for guaranteed legibility over busy covers
            Text(verticalTitle)
                .font(.system(size: width >= 30 ? 11.5 : 10.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .lineSpacing(0.5)
                .padding(.vertical, 6)
                .padding(.horizontal, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black.opacity(0.46))
                )
                .padding(.horizontal, 2)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? palette.accent : Color.white.opacity(0.22),
                lineWidth: isSelected ? 1.5 : 0.6
            )
        )
        .shadow(color: Color.black.opacity(0.22), radius: 4, x: 1, y: 2)
        .rotationEffect(.degrees(tiltDegrees), anchor: .bottomLeading)
        .accessibilityLabel(book.title)
    }
}

// MARK: - 3D Wooden / Theme-Tinted Shelf Plank + Hanging Ribbon Tag

private struct WoodenShelfPlankBar: View {
    let palette: AppSkinPalette
    let colorScheme: ColorScheme
    let ribbonNumber: Int
    let plankHeight: CGFloat
    let ribbonSize: CGSize

    private var isDark: Bool { colorScheme == .dark }

    private struct CachedPlankColors {
        let top: Color
        let mid: Color
        let underside: Color
        let ribbonTop: Color
        let ribbonBottom: Color
    }

    @MainActor
    private static var plankColorCache: [String: CachedPlankColors] = [:]

    private var resolvedPlankColors: CachedPlankColors {
        let key = "\(palette.skinKind.rawValue)|\(isDark ? "D" : "L")|\(palette.accent.description)|\(palette.cardSurface.description)"
        if let hit = Self.plankColorCache[key] {
            return hit
        }
        let accentUI = UIColor(palette.accent)
        let inkUI = UIColor(palette.inkPrimary)
        let built = CachedPlankColors(
            top: Color(uiColor: ThemeColorExtractor.blend(UIColor(palette.cardSurface), with: accentUI, ratio: isDark ? 0.16 : 0.18)),
            mid: Color(uiColor: ThemeColorExtractor.blend(UIColor(palette.cardBorder), with: accentUI, ratio: isDark ? 0.28 : 0.36)),
            underside: Color(uiColor: ThemeColorExtractor.blend(inkUI, with: accentUI, ratio: 0.42)).opacity(isDark ? 0.72 : 0.56),
            ribbonTop: Color(uiColor: ThemeColorExtractor.blend(accentUI, with: inkUI, ratio: isDark ? 0.14 : 0.24)),
            ribbonBottom: Color(uiColor: ThemeColorExtractor.blend(accentUI, with: inkUI, ratio: isDark ? 0.28 : 0.38))
        )
        if Self.plankColorCache.count > 24 { Self.plankColorCache.removeAll(keepingCapacity: true) }
        Self.plankColorCache[key] = built
        return built
    }

    private var plankTopColor: Color { resolvedPlankColors.top }
    private var plankMidColor: Color { resolvedPlankColors.mid }
    private var plankUndersideColor: Color { resolvedPlankColors.underside }
    private var ribbonFillTop: Color { resolvedPlankColors.ribbonTop }
    private var ribbonFillBottom: Color { resolvedPlankColors.ribbonBottom }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // Cast shadow + wooden shelf plank
            RoundedRectangle(cornerRadius: plankHeight * 0.42, style: .continuous)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: plankTopColor, location: 0.0),
                            .init(color: plankMidColor, location: 0.48),
                            .init(color: plankUndersideColor, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(height: plankHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: plankHeight * 0.42, style: .continuous)
                        .strokeBorder(Color.white.opacity(isDark ? 0.10 : 0.38), lineWidth: 0.6)
                )
                .shadow(color: palette.shelfShadow.opacity(isDark ? 0.65 : 0.42), radius: 7, y: 4)

            // Hanging notched ribbon bookmark tag on the right end
            NotchedRibbonTag(
                number: ribbonNumber,
                topColor: ribbonFillTop,
                bottomColor: ribbonFillBottom,
                textColor: palette.primaryButtonFg
            )
            .frame(width: ribbonSize.width, height: ribbonSize.height)
            .offset(x: -14, y: plankHeight - 2)
        }
        .padding(.bottom, 6)
    }
}

private struct NotchedRibbonTag: View {
    let number: Int
    let topColor: Color
    let bottomColor: Color
    let textColor: Color

    var body: some View {
        ZStack {
            RibbonBookmarkShape()
                .fill(
                    LinearGradient(
                        colors: [topColor, bottomColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color.black.opacity(0.22), radius: 3, y: 2)

            Text("\(number)")
                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                .foregroundStyle(textColor)
                .offset(y: -2)
        }
    }
}

private struct RibbonBookmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let notchDepth = min(6, rect.height * 0.22)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - notchDepth))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Featured Standing Book Metadata Strip

private struct FeaturedSpineInfoRow: View {
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let palette: AppSkinPalette
    let onTap: () -> Void

    @State private var cachedInfo: (key: String, currentTitle: String, latestTitle: String?)?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private var cacheKey: String {
        "\(book.id.uuidString)-\(book.currentChapterIndex)-\(book.totalChapters)-\(book.lastUpdateCheckAt?.timeIntervalSinceReferenceDate ?? 0)"
    }

    private var fallbackCurrentTitle: String {
        book.totalChapters > 0 ? "第 \(book.currentChapterIndex + 1) 章" : "准备开始阅读"
    }

    private var resolvedCurrentTitle: String {
        if let cachedInfo, cachedInfo.key == cacheKey { return cachedInfo.currentTitle }
        return fallbackCurrentTitle
    }

    private var resolvedLatestLine: String? {
        let dateStr = Self.dateFormatter.string(from: book.lastChapterDiscoveredAt ?? book.lastUpdateCheckAt ?? book.lastReadAt)
        if let cachedInfo, cachedInfo.key == cacheKey, let latest = cachedInfo.latestTitle, !latest.isEmpty {
            return "最新 · \(latest) · \(dateStr)"
        }
        if book.totalChapters > 0 {
            return "共 \(book.totalChapters) 章 · \(dateStr)"
        }
        return nil
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)

                    Text(resolvedCurrentTitle)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)

                    if let latestLine = resolvedLatestLine {
                        Text(latestLine)
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: cacheKey) {
            let key = cacheKey
            if let hit = Self.sharedRowChapterCache[key] {
                cachedInfo = (key, hit.current, hit.latest)
                return
            }
            let targetBookID = book.id
            let targetIndex = book.currentChapterIndex
            // Fetch only 2 chapter titles via FetchDescriptor(fetchLimit: 1) instead of faulting all 5,000 chapters.
            var currentDesc = FetchDescriptor<Chapter>(
                predicate: #Predicate<Chapter> { ch in
                    ch.book?.id == targetBookID && ch.index == targetIndex
                }
            )
            currentDesc.fetchLimit = 1
            var latestDesc = FetchDescriptor<Chapter>(
                predicate: #Predicate<Chapter> { ch in
                    ch.book?.id == targetBookID
                },
                sortBy: [SortDescriptor(\.index, order: .reverse)]
            )
            latestDesc.fetchLimit = 1
            let currentTitle = (try? modelContext.fetch(currentDesc).first?.title) ?? fallbackCurrentTitle
            let latestTitle = try? modelContext.fetch(latestDesc).first?.title
            if Self.sharedRowChapterCache.count >= 512 {
                Self.sharedRowChapterCache.removeAll(keepingCapacity: true)
            }
            Self.sharedRowChapterCache[key] = (currentTitle, latestTitle)
            cachedInfo = (key, currentTitle, latestTitle)
        }
    }

    @MainActor private static var sharedRowChapterCache: [String: (current: String, latest: String?)] = [:]
}

// MARK: - 4-Column Wooden Plank Shelf Row

private struct PlankGridRowView<BookMenu: View>: View {
    let rowIndex: Int
    let rowBooks: [Book]
    let columns: Int
    let palette: AppSkinPalette
    let colorScheme: ColorScheme
    let shelfNamespace: Namespace.ID
    let isBatchEditing: Bool
    let selectedBookIDs: Set<UUID>
    let onToggleSelection: (Book) -> Void
    let onOpenBook: (Book, String) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> BookMenu

    var body: some View {
        VStack(spacing: 0) {
            // 4 covers resting directly on the plank
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(rowBooks) { book in
                    let isSelected = selectedBookIDs.contains(book.id)
                    ZStack(alignment: .topLeading) {
                        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 7, palette: palette)
                            .aspectRatio(0.72, contentMode: .fit)

                        if book.unreadUpdateCount > 0 && !isBatchEditing {
                            Text("+\(min(book.unreadUpdateCount, 99))")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 2)
                                .background(
                                    palette.destructiveInk,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .padding(4)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if isBatchEditing {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                .background(palette.cardSurface.opacity(0.92), in: Circle())
                                .padding(4)
                        }
                    }
                    .opacity(isBatchEditing && !isSelected ? 0.68 : 1)
                    .frame(maxWidth: .infinity)
                    .matchedTransitionSource(id: "plank-grid-\(book.id)", in: shelfNamespace)
                    .bookTransitionAnchor(sourceID: "plank-grid-\(book.id)", bookID: book.id)
                    .ipadHoverLift()
                    .onTapGesture {
                        if isBatchEditing {
                            onToggleSelection(book)
                        } else {
                            onOpenBook(book, "plank-grid-\(book.id)")
                        }
                    }
                    .bookshelfBookLongPress(for: book) {
                        contextMenuBuilder(book)
                    }
                }
                if rowBooks.count < columns {
                    ForEach(0..<(columns - rowBooks.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, 8)

            // 3D Wooden Plank + Row Ribbon Bookmark
            WoodenShelfPlankBar(
                palette: palette,
                colorScheme: colorScheme,
                ribbonNumber: rowIndex + 1,
                plankHeight: 8.5,
                ribbonSize: CGSize(width: 20, height: 26)
            )

            // Aligned titles & chapter progress underneath the plank
            HStack(alignment: .top, spacing: 12) {
                ForEach(rowBooks) { book in
                    VStack(spacing: 2) {
                        Text(book.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text(Self.progressCaption(for: book))
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if isBatchEditing {
                            onToggleSelection(book)
                        } else {
                            onOpenBook(book, "plank-grid-\(book.id)")
                        }
                    }
                }
                if rowBooks.count < columns {
                    ForEach(0..<(columns - rowBooks.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
        }
        .padding(.bottom, 6)
    }

    private static func progressCaption(for book: Book) -> String {
        if book.readingStatus == .finished {
            return "已读完"
        }
        if book.totalChapters <= 0 {
            return "尚未阅读"
        }
        return "读至第 \(book.currentChapterIndex + 1) 章"
    }
}
