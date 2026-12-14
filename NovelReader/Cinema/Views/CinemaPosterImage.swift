import SwiftUI
import UIKit

/// In-memory NSCache for cinema posters (supports Douban Referer headers so posters never 403).
final class CinemaPosterCache: @unchecked Sendable {
    static let shared = CinemaPosterCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 220
        c.totalCostLimit = 80 * 1024 * 1024
        return c
    }()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 150 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.timeoutIntervalForRequest = 14
        return URLSession(configuration: cfg)
    }()

    private init() {}

    func cachedImage(for urlString: String) -> UIImage? {
        cache.object(forKey: urlString as NSString)
    }

    func loadImage(from urlString: String) async -> UIImage? {
        if let hit = cache.object(forKey: urlString as NSString) {
            return hit
        }
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        if let host = url.host?.lowercased(), host.contains("doubanio.com") || host.contains("douban.com") {
            req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        }
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: urlString as NSString, cost: data.count)
        return img
    }
}

struct CinemaPosterImage: View {
    let urlString: String?
    let title: String
    let palette: AppSkinPalette
    var cornerRadius: CGFloat = 14

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    palette.accent.opacity(0.22),
                    palette.cardElevated
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let image {
                GeometryReader { geo in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "film")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(palette.inkMuted.opacity(0.75))
                    Text(title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 8)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.6)
        )
        .task(id: urlString) {
            guard let urlString, !urlString.isEmpty else {
                image = nil
                return
            }
            if let hit = CinemaPosterCache.shared.cachedImage(for: urlString) {
                image = hit
                return
            }
            image = await CinemaPosterCache.shared.loadImage(from: urlString)
        }
    }
}

/// Standard 2:3 vertical poster card used across Cinema Shelf, Rankings, and Search.
struct CinemaPosterCard: View {
    let item: CinemaItem
    let palette: AppSkinPalette
    var showSourceBadge: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                CinemaPosterImage(
                    urlString: item.coverURL,
                    title: item.title,
                    palette: palette,
                    cornerRadius: 14
                )
                .aspectRatio(2.0 / 3.0, contentMode: .fit)

                if let rating = item.ratingText {
                    HStack(spacing: 2) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(rating)
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                    }
                    .foregroundStyle(AppSkinPalette.media.ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(AppSkinPalette.media.scrim.opacity(0.68), in: Capsule())
                    .padding(6)
                }

                if showSourceBadge {
                    VStack {
                        Spacer()
                        HStack {
                            Text(item.originSource.badgeName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(AppSkinPalette.media.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(AppSkinPalette.media.scrim.opacity(0.68), in: Capsule())
                            Spacer()
                        }
                        .padding(6)
                    }
                }
            }

            Text(item.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)

            Text(item.year ?? item.mediaType.displayName)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
