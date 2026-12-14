import SwiftUI
import UIKit

/// Annual reading summary value snapshot calculated deterministically from reading sessions & notes.
struct AnnualReadingReport: Equatable, Sendable {
    struct MonthBar: Identifiable, Equatable, Sendable {
        let month: Int
        let minutes: Int
        var id: Int { month }
    }

    struct TopBook: Identifiable, Equatable, Sendable {
        let bookID: UUID
        let title: String
        let minutes: Int
        var id: UUID { bookID }
    }

    let year: Int
    let totalReadingMinutes: Int
    let totalListeningMinutes: Int
    let activeDays: Int
    let longestStreakDays: Int
    let totalNotesCount: Int
    let distinctBooksCount: Int
    let peakMonth: Int?
    let monthlyBars: [MonthBar]
    let topBooks: [TopBook]

    var totalMinutes: Int { totalReadingMinutes + totalListeningMinutes }
    var formattedTotalHours: String {
        String(format: "%.1f", Double(totalMinutes) / 60.0)
    }
}

enum AnnualReportCalculator {
    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func compute(
        year: Int,
        sessions: [ReadingSessionSnapshot],
        notes: [(createdAt: Date, bookID: UUID)]
    ) -> AnnualReadingReport {
        let prefix = String(format: "%04d-", year)
        let yearSessions = sessions.filter { $0.dayKey.hasPrefix(prefix) }

        var readSec = 0
        var listenSec = 0
        var daySet = Set<String>()
        var monthSeconds: [Int: Int] = [:]
        var bookSeconds: [UUID: (title: String, seconds: Int)] = [:]

        for s in yearSessions {
            let secs = max(0, s.durationSeconds)
            guard secs > 0 else { continue }
            if s.activityKind == .listening {
                listenSec += secs
            } else {
                readSec += secs
            }
            daySet.insert(s.dayKey)
            let parts = s.dayKey.split(separator: "-")
            if parts.count >= 2, let m = Int(parts[1]), (1...12).contains(m) {
                monthSeconds[m, default: 0] += secs
            }
            if let bookID = s.bookID {
                let prev = bookSeconds[bookID]
                bookSeconds[bookID] = (prev?.title.isEmpty == false ? prev!.title : s.bookTitle, (prev?.seconds ?? 0) + secs)
            }
        }

        let cal = Calendar.current
        let notesInYear = notes.filter { cal.component(.year, from: $0.createdAt) == year }.count

        let sortedDays = daySet.sorted()
        let formatter = Self.dayKeyFormatter
        var longest = 0
        var run = 0
        var previousDate: Date? = nil
        for key in sortedDays {
            guard let date = formatter.date(from: key) else { continue }
            if let prev = previousDate,
               let nextExpected = cal.date(byAdding: .day, value: 1, to: prev),
               cal.isDate(date, inSameDayAs: nextExpected) {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previousDate = date
        }

        let bars = (1...12).map { m in
            AnnualReadingReport.MonthBar(month: m, minutes: (monthSeconds[m] ?? 0) / 60)
        }
        let peakMonth = bars.filter { $0.minutes > 0 }.max(by: { $0.minutes < $1.minutes })?.month

        let top = bookSeconds
            .map { AnnualReadingReport.TopBook(bookID: $0.key, title: $0.value.title.isEmpty ? "未命名书籍" : $0.value.title, minutes: $0.value.seconds / 60) }
            .filter { $0.minutes > 0 }
            .sorted { lhs, rhs in
                if lhs.minutes != rhs.minutes { return lhs.minutes > rhs.minutes }
                return lhs.title < rhs.title
            }

        return AnnualReadingReport(
            year: year,
            totalReadingMinutes: readSec / 60,
            totalListeningMinutes: listenSec / 60,
            activeDays: daySet.count,
            longestStreakDays: longest,
            totalNotesCount: notesInYear,
            distinctBooksCount: bookSeconds.count,
            peakMonth: peakMonth,
            monthlyBars: bars,
            topBooks: Array(top.prefix(5))
        )
    }
}

/// Editorial Annual Reading Report & Shareable Poster Sheet.
struct AnnualReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let sessions: [ReadingSessionSnapshot]
    let notes: [(createdAt: Date, bookID: UUID)]

    @State private var selectedYear: Int = Calendar.current.component(.year, from: .now)
    @State private var shareImage: UIImage? = nil
    @State private var showShareSheet = false
    @State private var feedbackText: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var availableYears: [Int] {
        let current = Calendar.current.component(.year, from: .now)
        var years = Set([current])
        for s in sessions {
            if let y = Int(s.dayKey.prefix(4)), y >= 2020, y <= current + 1 {
                years.insert(y)
            }
        }
        return years.sorted(by: >)
    }

    private var report: AnnualReadingReport {
        AnnualReportCalculator.compute(year: selectedYear, sessions: sessions, notes: notes)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if availableYears.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(availableYears, id: \.self) { year in
                                    let active = (year == selectedYear)
                                    Button {
                                        withAnimation(AppMotion.snappy) { selectedYear = year }
                                    } label: {
                                        Text("\(year) 年")
                                            .font(.caption.weight(active ? .semibold : .regular))
                                            .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 34)
                                            .background(active ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    reportPosterCanvas(report)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: palette.shelfShadow.opacity(0.8), radius: 16, y: 6)

                    if let feedbackText {
                        Text(feedbackText)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    HStack(spacing: 12) {
                        Button {
                            if let img = renderPoster(report) {
                                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                feedbackText = "已保存 \(selectedYear) 年度书房报告到相册"
                            }
                        } label: {
                            Label("存至相册", systemImage: "photo.badge.arrow.down")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .studyCard(palette, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)

                        Button {
                            if let img = renderPoster(report) {
                                shareImage = img
                                showShareSheet = true
                            }
                        } label: {
                            Label("分享年度报告", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("\(selectedYear) 年度阅读报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let img = shareImage {
                    NotesActivityShareSheet(items: [img])
                }
            }
        }
    }

    private func reportPosterCanvas(_ report: AnnualReadingReport) -> some View {
        let maxMonthMins = max(1, report.monthlyBars.map(\.minutes).max() ?? 1)

        return ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            ProceduralPaperTextureView(texture: .xuanPaper, intensity: 0.42, isDark: colorScheme == .dark)

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(report.year) ANNUAL READING ARCHIVE")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(palette.accent)
                        Text("\(report.year) 观页书房年度回望")
                            .font(.bookSerif(size: 22, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                    }
                    Spacer()
                    Text("\(report.year)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(palette.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                // 4 Core Metrics
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    statTile(value: "\(report.formattedTotalHours) 小时", label: "全年累计阅读与听书")
                    statTile(value: "\(report.activeDays) 天", label: "全年相伴（最长连读 \(report.longestStreakDays) 天）")
                    statTile(value: "\(report.distinctBooksCount) 本", label: "年度展卷书目")
                    statTile(value: "\(report.totalNotesCount) 条", label: "全年划线与批注")
                }

                // 12-Month Rhythm Bar Chart
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("12 个月阅读节律")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        if let peak = report.peakMonth {
                            Text("最沉浸月份：\(peak) 月")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.accent)
                        }
                    }

                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(report.monthlyBars) { bar in
                            let ratio = CGFloat(bar.minutes) / CGFloat(maxMonthMins)
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(bar.month == report.peakMonth ? palette.accent : palette.accent.opacity(bar.minutes > 0 ? 0.45 : 0.12))
                                    .frame(height: max(6, ratio * 66))
                                Text("\(bar.month)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 86, alignment: .bottom)
                }
                .padding(12)
                .background(palette.cardSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // Top 5 Books
                if !report.topBooks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("年度最爱书单 Top \(report.topBooks.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)

                        ForEach(Array(report.topBooks.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 8) {
                                Text("\(idx + 1)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(idx == 0 ? palette.primaryButtonFg : palette.accent)
                                    .frame(width: 20, height: 20)
                                    .background(idx == 0 ? palette.accent : palette.accent.opacity(0.14), in: Circle())
                                Text("《\(item.title)》")
                                    .font(.bookSerif(size: 13.5, weight: .semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.minutes >= 60 ? String(format: "%.1f 小时", Double(item.minutes) / 60.0) : "\(item.minutes) 分钟")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                    .padding(12)
                    .background(palette.cardSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                HStack {
                    Text("岁暮回望 · 纸墨生香")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Spacer()
                    Text("观页书房")
                        .font(.bookSerif(size: 11, weight: .bold))
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity)
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.cardSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @MainActor
    private func renderPoster(_ report: AnnualReadingReport) -> UIImage? {
        let renderer = ImageRenderer(content: reportPosterCanvas(report).frame(width: 390))
        renderer.scale = 3.0
        return renderer.uiImage
    }
}
