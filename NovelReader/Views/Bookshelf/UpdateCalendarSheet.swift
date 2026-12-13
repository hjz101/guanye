import SwiftUI

/// Visual 7-day serial update calendar + per-book update window predictions and hiatus alerts.
struct UpdateCalendarSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]
    let onOpenBook: (UUID) -> Void

    @State private var store = UpdateCadenceStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let week = store.last7DaySummaries()
        let maxChapters = max(1, week.map(\.chapterCount).max() ?? 1)
        let predictions = store.predictions(for: books)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 7-Day Update Bar Calendar
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("近 7 日追更日历", systemImage: "calendar.badge.clock")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            let weekTotal = week.reduce(0) { $0 + $1.chapterCount }
                            Text("共新增 \(weekTotal) 章")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }

                        HStack(alignment: .bottom, spacing: 10) {
                            ForEach(Array(week.enumerated()), id: \.offset) { idx, day in
                                VStack(spacing: 6) {
                                    Text(day.chapterCount > 0 ? "+\(day.chapterCount)" : "")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(palette.accent)
                                        .frame(height: 14)

                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(
                                            day.chapterCount > 0
                                                ? (idx == week.count - 1 ? palette.accent : palette.accent.opacity(0.62))
                                                : palette.inkMuted.opacity(0.18)
                                        )
                                        .frame(height: max(8, CGFloat(day.chapterCount) / CGFloat(maxChapters) * 76))

                                    Text(day.label)
                                        .font(.caption2.weight(idx == week.count - 1 ? .bold : .regular))
                                        .foregroundStyle(idx == week.count - 1 ? palette.accent : palette.inkSecondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(height: 112, alignment: .bottom)

                        if let today = week.last, !today.bookTitles.isEmpty {
                            Text("今日更新：\(today.bookTitles.joined(separator: "、"))")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(16)
                    .studyCard(palette, cornerRadius: 18)

                    // Per-Book Update Cadence Predictions
                    VStack(alignment: .leading, spacing: 10) {
                        Text("追更规律预测（\(predictions.count) 本在线小说）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)

                        if predictions.isEmpty {
                            Text("书架暂无在线追更小说，打开「追更雷达」检查更新后将自动统计每本书的更新规律。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .studyCard(palette, cornerRadius: 14)
                        } else {
                            ForEach(predictions) { item in
                                Button {
                                    dismiss()
                                    onOpenBook(item.bookID)
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Text(item.bookTitle)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(palette.inkPrimary)
                                                    .lineLimit(1)
                                                if item.isHiatus {
                                                    Text("断更 \(item.daysSinceLastUpdate ?? 7)+ 天")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(palette.primaryButtonFg)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(palette.inkMuted, in: Capsule())
                                                }
                                            }
                                            Text(item.peakHourRangeLabel)
                                                .font(.caption)
                                                .foregroundStyle(palette.inkSecondary)
                                        }

                                        Spacer(minLength: 6)

                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text(item.totalAddedLast14Days > 0
                                                 ? String(format: "日均 %.1f 章", item.avgChaptersPerDay)
                                                 : "待统计")
                                                .font(.caption.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(item.totalAddedLast14Days > 0 ? palette.accent : palette.inkMuted)
                                            if item.totalAddedLast14Days > 0 {
                                                Text("近14日 +\(item.totalAddedLast14Days) 章")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(palette.inkMuted)
                                            }
                                        }
                                    }
                                    .padding(14)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("追更日历与规律预测")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
