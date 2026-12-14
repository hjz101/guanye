import SwiftData
import SwiftUI

struct FattenGoalManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]
    let onOpenBook: (Book) -> Void

    @State private var alertManager = FattenGoalAlertManager.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var fatteningBooks: [Book] {
        books.filter { $0.readingStatus == .fattening }
    }

    private var ripeBooks: [Book] {
        fatteningBooks.filter(\.isFattenGoalReached)
    }

    private var growingBooks: [Book] {
        fatteningBooks.filter { !$0.isFattenGoalReached }
    }

    private var candidateOnlineBooks: [Book] {
        books.filter { $0.isOnlineNovel && $0.readingStatus != .fattening && $0.readingStatus != .finished }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        statTile(title: "已肥可宰", value: "\(ripeBooks.count)", tint: palette.accent)
                        statTile(title: "养肥中", value: "\(growingBooks.count)", tint: .orange)
                    }
                    .padding(.vertical, 4)
                    .studyListRow(palette)

                    Toggle("达标时发送本地通知提醒", isOn: Binding(
                        get: { alertManager.notifyOnGoalReached },
                        set: { newVal in
                            Task { await alertManager.setNotifyEnabledWithPermissionCheck(newVal) }
                        }
                    ))
                    .font(.subheadline)
                    .tint(palette.accent)
                    .studyListRow(palette)

                    if alertManager.permissionDenied {
                        Text("未开启通知权限，请在系统设置中允许「观页」发送通知。")
                            .font(.caption2)
                            .foregroundStyle(palette.destructiveInk)
                            .studyListRow(palette)
                    }
                }

                if !ripeBooks.isEmpty {
                    Section("已肥可宰（\(ripeBooks.count) 本）") {
                        ForEach(ripeBooks) { book in
                            fatteningBookRow(book, isRipe: true)
                                .studyListRow(palette)
                        }
                    }
                }

                if !growingBooks.isEmpty {
                    Section("正在养肥（\(growingBooks.count) 本）") {
                        ForEach(growingBooks) { book in
                            fatteningBookRow(book, isRipe: false)
                                .studyListRow(palette)
                        }
                    }
                }

                if fatteningBooks.isEmpty {
                    ContentUnavailableView(
                        "养肥池暂无连载书",
                        systemImage: "hourglass",
                        description: Text("从下方选择连载书籍加入养肥池，或长按书架书籍设定目标章数。")
                    )
                    .listRowBackground(Color.clear)
                }

                if !candidateOnlineBooks.isEmpty {
                    Section("快速加入养肥池") {
                        ForEach(candidateOnlineBooks.prefix(8)) { book in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(book.title)
                                        .font(.bookSerif(size: 14, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Text("当前共 \(book.totalChapters) 章 · 未读 \(unreadRemaining(for: book)) 章")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                                Button("养 30 章") {
                                    book.readingStatus = .fattening
                                    book.fattenTargetChapters = 30
                                    alertManager.resetNotificationMilestone(for: book.id)
                                    try? modelContext.save()
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                                .buttonStyle(.plain)
                            }
                            .studyListRow(palette)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("养肥开宰提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func statTile(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func unreadRemaining(for book: Book) -> Int {
        max(0, book.totalChapters - book.currentChapterIndex - 1)
    }

    private func fatteningBookRow(_ book: Book, isRipe: Bool) -> some View {
        let unread = unreadRemaining(for: book)
        let target = max(5, book.resolvedFattenTarget)
        let progress = min(1.0, Double(unread) / Double(target))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(book.title)
                    .font(.bookSerif(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Spacer()
                if isRipe {
                    Button("立即开宰") {
                        book.readingStatus = .reading
                        alertManager.resetNotificationMilestone(for: book.id)
                        try? modelContext.save()
                        dismiss()
                        onOpenBook(book)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .buttonStyle(.plain)
                } else {
                    Button("移出") {
                        book.readingStatus = .reading
                        try? modelContext.save()
                    }
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .buttonStyle(.plain)
                }
            }

            ProgressView(value: progress)
                .tint(isRipe ? palette.accent : .orange)

            HStack {
                Text("已攒 \(unread) / 目标 \(target) 章")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Stepper(
                    "",
                    value: Binding(
                        get: { book.resolvedFattenTarget },
                        set: { newVal in
                            book.fattenTargetChapters = min(300, max(5, newVal))
                            alertManager.resetNotificationMilestone(for: book.id)
                            try? modelContext.save()
                        }
                    ),
                    in: 5...300,
                    step: 5
                )
                .labelsHidden()
                .scaleEffect(0.85, anchor: .trailing)
            }
        }
        .padding(.vertical, 4)
    }
}
