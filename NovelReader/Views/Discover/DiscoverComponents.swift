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
}

struct DiscoverShelfState: Identifiable {
    let id: String
    let sourceURL: String
    let sourceName: String
    let kind: LegadoExploreKind?
    var title: String
    var books: [SearchBookResult]
    var isLoading: Bool
    var hasLoaded: Bool = true
    var errorMessage: String?
}

// MARK: - Tactile 3D Hardcover Thumbnail for Discover Books (Layout-Isolated, Zero Overflow)

struct DiscoverHardcoverThumb: View {
    let title: String
    let author: String
    let coverURL: String?
    var badge: String? = nil
    let palette: AppSkinPalette
    var compact: Bool = false

    var body: some View {
        ZStack(alignment: .trailing) {
            // Subtle stacked paper page-edge depth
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
        .shadow(color: AppSkinPalette.covers.shade.opacity(0.18), radius: compact ? 4 : 7, x: 2, y: compact ? 2 : 4)
    }

    @ViewBuilder
    private var coverSurface: some View {
        if let coverURL, !coverURL.isEmpty {
            CachedCoverImage(urlString: coverURL) {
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

/// Shared book card row used by `SourceSearchView` cross-source search results.
struct DiscoverBookRow: View {
    let item: SearchBookResult
    var rankNumber: Int? = nil
    var showSourceBadge: Bool = true
    let palette: AppSkinPalette

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DiscoverHardcoverThumb(
                title: item.title,
                author: item.author,
                coverURL: item.coverURL,
                badge: rankNumber.map { $0 <= 20 ? "\($0)" : "" },
                palette: palette,
                compact: true
            )
            .frame(width: 56, height: 78)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top) {
                    Text(item.title)
                        .font(.bookSerif(size: 16.5, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    if showSourceBadge {
                        Spacer(minLength: 6)
                        Text(item.sourceName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                            .lineLimit(1)
                    }
                }

                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }

                if let latest = item.latestChapter, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .studyCard(palette)
    }
}
