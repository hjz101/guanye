import SwiftUI

/// Lightweight in-memory session cache so returning to Discover or toggling between
/// "全部聚合" and individual sources renders instantaneously (0ms) without re-running heavy JS.
@Observable
@MainActor
final class DiscoverExploreCache {
    static let shared = DiscoverExploreCache()

    var kindsBySource: [String: [LegadoExploreKind]] = [:]
    var booksByKey: [String: [SearchBookResult]] = [:]
    var revision: Int = 0

    @ObservationIgnored private var sourceSignatures: [String: BookSourceRuleSignature] = [:]

    /// Invalidate URL-keyed results when the exact rules change, including invalid JSON.
    @discardableResult
    func synchronizeSources(_ signatures: [BookSourceRuleSignature]) -> Set<String> {
        var next: [String: BookSourceRuleSignature] = [:]
        for signature in signatures where next[signature.sourceURL] == nil {
            next[signature.sourceURL] = signature
        }
        let changed = Set(sourceSignatures.keys).union(next.keys).filter { sourceSignatures[$0] != next[$0] }
        for url in changed { invalidate(sourceURL: url, notify: false) }
        sourceSignatures = next
        return changed
    }

    func cacheKey(sourceURL: String, kindID: String) -> String {
        "\(sourceURL)::\(kindID)"
    }

    func invalidate(sourceURL: String? = nil, notify: Bool = true) {
        if let sourceURL {
            kindsBySource.removeValue(forKey: sourceURL)
            let prefix = "\(sourceURL)::"
            booksByKey = booksByKey.filter { !$0.key.hasPrefix(prefix) }
        } else {
            kindsBySource.removeAll()
            booksByKey.removeAll()
        }
        if notify {
            revision &+= 1
        }
    }

    /// Clears only cached book lists for `sourceURL` while keeping `kindsBySource` intact so the
    /// quick filter bar and multi-mode source detection stay stable while fresh kinds/books stream in.
    func invalidateBooks(sourceURL: String) {
        let prefix = "\(sourceURL)::"
        booksByKey = booksByKey.filter { !$0.key.hasPrefix(prefix) }
    }

    /// Optimistically reflects a user's selected filter option in cached kinds for 0ms UI feedback.
    func optimisticallySelectFilter(sourceURL: String, filterID: String, option: String) {
        guard var list = kindsBySource[sourceURL],
              let idx = list.firstIndex(where: { $0.id == filterID }) else { return }
        let old = list[idx]
        list[idx] = LegadoExploreKind(
            id: old.id,
            title: old.title,
            url: old.url,
            isHeader: old.isHeader,
            kindType: old.kindType,
            options: old.options,
            selectedValue: option,
            action: old.action,
            flexBasisPercent: old.flexBasisPercent
        )
        kindsBySource[sourceURL] = list
    }
}

struct DiscoverShelfState: Identifiable, Equatable {
    let id: String
    let sourceURL: String
    let sourceName: String
    let kind: LegadoExploreKind?
    var title: String
    var books: [SearchBookResult]
    var isLoading: Bool
    var hasLoaded: Bool = true
    var errorMessage: String?

    static func == (lhs: DiscoverShelfState, rhs: DiscoverShelfState) -> Bool {
        lhs.id == rhs.id
            && lhs.sourceURL == rhs.sourceURL
            && lhs.sourceName == rhs.sourceName
            && lhs.title == rhs.title
            && lhs.isLoading == rhs.isLoading
            && lhs.hasLoaded == rhs.hasLoaded
            && lhs.errorMessage == rhs.errorMessage
            && lhs.books.count == rhs.books.count
            && zip(lhs.books, rhs.books).allSatisfy { $0.id == $1.id && $0.coverURL == $1.coverURL }
    }
}

// MARK: - Tactile 3D Hardcover Thumbnail for Discover Books (Layout-Isolated, Zero Overflow)

struct DiscoverHardcoverThumb: View, Equatable {
    let title: String
    let author: String
    let coverURL: String?
    var referer: String? = nil
    var badge: String? = nil
    let palette: AppSkinPalette
    var compact: Bool = false

    nonisolated static func == (lhs: DiscoverHardcoverThumb, rhs: DiscoverHardcoverThumb) -> Bool {
        lhs.title == rhs.title
            && lhs.author == rhs.author
            && lhs.coverURL == rhs.coverURL
            && lhs.referer == rhs.referer
            && lhs.badge == rhs.badge
            && lhs.compact == rhs.compact
            && lhs.palette.isDarkAppearance == rhs.palette.isDarkAppearance
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Subtle stacked paper page-edge depth; shadow lives on this solid shape so CoreAnimation avoids offscreen passes.
            RoundedRectangle(cornerRadius: compact ? 5 : 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            AppSkinPalette.covers.pageNear,
                            AppSkinPalette.covers.thumbnailPageFar
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .padding(.vertical, 2)
                .offset(x: compact ? 2 : 3)
                .shadow(color: AppSkinPalette.covers.shade.opacity(0.18), radius: compact ? 4 : 7, x: 2, y: compact ? 2 : 4)

            // Layout-neutral cover box: Color.clear.overlay guarantees `.scaledToFill()` NEVER expands parent bounds
            Color.clear
                .overlay {
                    coverSurface
                }
                .clipped()
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 2.5,
                        bottomLeadingRadius: 2.5,
                        bottomTrailingRadius: compact ? 5 : 8,
                        topTrailingRadius: compact ? 5 : 8
                    )
                )
                .overlay(alignment: .leading) {
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [AppSkinPalette.covers.shade.opacity(0.28), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: compact ? 4 : 6)
                        Rectangle()
                            .fill(AppSkinPalette.covers.highlight.opacity(0.20))
                            .frame(width: 0.8)
                    }
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .topLeading) {
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(AppSkinPalette.covers.highlight)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                            .background(AppSkinPalette.covers.shade.opacity(0.55), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(5)
                    }
                }
        }
        .padding(.trailing, compact ? 2 : 3)
    }

    @ViewBuilder
    private var coverSurface: some View {
        if let coverURL, !coverURL.isEmpty {
            CachedCoverImage(urlString: coverURL, referer: referer) {
                clothFallback
            }
        } else {
            clothFallback
        }
    }

    private var clothFallback: some View {
        let style = clothColors(for: title)
        return ZStack {
            LinearGradient(
                colors: [style.top, style.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: compact ? 2 : 4) {
                Spacer(minLength: 4)
                Text(title)
                    .font(.bookSerif(size: compact ? 10 : 12.5, weight: .bold))
                    .foregroundStyle(AppSkinPalette.covers.thumbnailTitleInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(compact ? 2 : 3)
                    .padding(.horizontal, compact ? 4 : 7)
                if !compact && !author.isEmpty {
                    Text(author)
                        .font(.system(size: 8.5))
                        .foregroundStyle(AppSkinPalette.covers.highlight.opacity(0.72))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
                Spacer(minLength: 4)
            }
        }
    }

    private func clothColors(for seed: String) -> (top: Color, bottom: Color) {
        AppSkinPalette.covers.thumbnailCloth(for: seed)
    }
}
