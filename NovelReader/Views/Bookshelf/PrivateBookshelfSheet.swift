import SwiftUI

/// Biometric-gated Private Bookshelf ("藏书暗格") sheet for reading or restoring hidden books.
struct PrivateBookshelfSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let privateBooks: [Book]
    let onOpenBook: (Book) -> Void
    let onRestoreBook: (Book) -> Void
    let onDeleteBook: (Book) -> Void

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Header info banner
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .font(.title3)
                            .foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已通过\(PrivateBookshelfStore.shared.biometryDisplayName)解锁")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("暗格内的书籍不会出现在主书架、搜索结果与桌面小组件中。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 16)

                    if privateBooks.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "books.vertical.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(palette.accent.opacity(0.7))
                            Text("藏书暗格还是空的")
                                .font(.bookSerif(size: 16, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("在主书架中长按任意书籍，选择「移入藏书暗格」即可将其私密收纳至此。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .multilineTextAlignment(.center)
                        }
                        .padding(28)
                        .frame(maxWidth: .infinity)
                        .studyCard(palette, cornerRadius: 18)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(privateBooks) { book in
                                privateBookRow(book)
                            }
                        }
                    }
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("藏书暗格（\(privateBooks.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private func privateBookRow(_ book: Book) -> some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                    onOpenBook(book)
                }
            } label: {
                HStack(spacing: 12) {
                    HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 7)
                        .frame(width: 44, height: 62)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            .font(.bookSerif(size: 15.5, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)

                        Text(book.author.isEmpty ? "未知作者" : book.author)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)

                        Text("已读 \(Int(book.readingProgress * 100))% · 第 \(book.currentChapterIndex + 1) 章")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    onRestoreBook(book)
                }
            } label: {
                Text("移回")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移回主书架")

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    onDeleteBook(book)
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除书籍")
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 16)
    }
}
