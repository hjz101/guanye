import SwiftUI

struct ReaderBookmarksView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings

    let bookmarks: [Bookmark]
    let onSelect: (Bookmark) -> Void
    let onDelete: (Bookmark) -> Void

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            Group {
                if bookmarks.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 36))
                            .foregroundStyle(palette.accent)
                        Text("尚无书签")
                            .font(.bookSerif(size: 20, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("在阅读页点击右上角书签图标，即可在当前行夹入一枚书签。")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .studyCanvas(palette)
                } else {
                    List {
                        ForEach(bookmarks) { bookmark in
                            Button {
                                onSelect(bookmark)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(bookmark.chapterTitle)
                                            .font(.bookSerif(size: 15, weight: .semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(bookmark.createdAt, style: .date)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                    if !bookmark.excerpt.isEmpty {
                                        Text("“\(bookmark.excerpt)”")
                                            .font(.caption)
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(palette.cardSurface)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    onDelete(bookmark)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .studyCanvas(palette)
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkPrimary)
                }
            }
        }
    }
}
