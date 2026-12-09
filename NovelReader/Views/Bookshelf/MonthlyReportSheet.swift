import SwiftUI

/// Monthly reading report rendered as a long, theme-coloured study card and exported via ImageRenderer.
struct MonthlyReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let report: MonthlyReadingReport
    @State private var exportMessage: String?
    @State private var shareItem: ShareItem?

    private struct ShareItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                reportCard
                    .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("书房月报")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $shareItem) { item in
                BookExportShareSheet(url: item.url, onComplete: { shareItem = nil })
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }.foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存图片") { export() }
                        .foregroundStyle(palette.accent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let exportMessage {
                    Text(exportMessage)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.bottom, 8)
                }
            }
        }
    }

    private var reportCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("观页 · 书房月报")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                Text(report.monthKey)
                    .font(.bookSerif(size: 32, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Text("一页一页，走过这个月。")
                    .font(.bookSerif(size: 14, weight: .regular))
                    .foregroundStyle(palette.inkSecondary)
            }

            Divider().opacity(0.4)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(report.totalMinutes)")
                    .font(.system(size: 44, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accent)
                Text("分钟")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            statGrid

            if !report.topBookTitles.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最常读").font(.bookSerif(size: 16, weight: .semibold)).foregroundStyle(palette.inkSecondary)
                    ForEach(Array(report.topBookTitles.enumerated()), id: \.offset) { index, title in
                        HStack(spacing: 8) {
                            Text("\(index + 1)").font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.inkMuted)
                            Text(title).font(.subheadline).foregroundStyle(palette.inkPrimary).lineLimit(1)
                        }
                    }
                }
            }

            if let excerpt = report.topExcerpt {
                VStack(alignment: .leading, spacing: 8) {
                    Text("本月最长摘录").font(.bookSerif(size: 16, weight: .semibold)).foregroundStyle(palette.inkSecondary)
                    Text(excerpt)
                        .font(.bookSerif(size: 14, weight: .regular))
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(6)
                        .padding(12)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(20)
        .studyCard(palette, cornerRadius: 22)
    }

    private var statGrid: some View {
        let items: [(String, String)] = [
            ("阅读", "\(report.readingSeconds / 60) 分钟"),
            ("听书", "\(report.listeningSeconds / 60) 分钟"),
            ("读过的日子", "\(report.activeDays) 天"),
            ("最长连续", "\(report.streakDays) 天"),
            ("摘录", "\(report.excerptCount) 条")
        ]
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0).font(.caption2).foregroundStyle(palette.inkMuted)
                    Text(item.1).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(palette.inkPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @MainActor
    private func export() {
        let renderer = ImageRenderer(content: reportCard.frame(width: 390))
        renderer.scale = 3.0
        guard let image = renderer.uiImage else {
            exportMessage = "图片生成失败"
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("观页月报-\(report.monthKey).png")
        guard let pngData = image.pngData(),
              (try? pngData.write(to: url)) != nil else {
            exportMessage = "图片保存失败"
            return
        }
        exportMessage = nil
        shareItem = ShareItem(url: url)
    }
}
