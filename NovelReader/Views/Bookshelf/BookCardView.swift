import SwiftUI
import UIKit

struct BookCardView: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BookCoverView(book: book)
                .aspectRatio(0.72, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 5, y: 3)

            Text(book.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .foregroundStyle(.primary)

            HStack(spacing: 4) {
                Text(book.sourceType.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(Int(book.readingProgress * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct BookListRowView: View {
    let book: Book

    var body: some View {
        HStack(spacing: 14) {
            BookCoverView(book: book)
                .frame(width: 54, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(book.title)
                    .font(.headline)
                    .lineLimit(1)

                Text(book.author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(book.sourceType.displayName)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())

                    if book.totalChapters > 0 {
                        Text("第 \(book.currentChapterIndex + 1)/\(book.totalChapters) 章")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

struct BookCoverView: View {
    let book: Book

    var body: some View {
        if let localRel = book.coverLocalPath,
           let uiImage = loadLocalCover(bookID: book.id, relativePath: localRel) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else if let remoteStr = book.coverRemoteURL, let url = URL(string: remoteStr) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholderCover
                }
            }
        } else {
            placeholderCover
        }
    }

    private var placeholderCover: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: coverGradientColors(for: book.title),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                Text(book.author)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
            .padding(8)
        }
    }

    private func loadLocalCover(bookID: UUID, relativePath: String) -> UIImage? {
        let dir = LocalFileStorage.booksRootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
        let url = dir.appendingPathComponent(relativePath)
        return UIImage(contentsOfFile: url.path)
    }

    private func coverGradientColors(for seed: String) -> [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.25, green: 0.37, blue: 0.56), Color(red: 0.14, green: 0.22, blue: 0.36)],
            [Color(red: 0.54, green: 0.32, blue: 0.24), Color(red: 0.34, green: 0.19, blue: 0.14)],
            [Color(red: 0.22, green: 0.45, blue: 0.38), Color(red: 0.13, green: 0.28, blue: 0.24)],
            [Color(red: 0.42, green: 0.31, blue: 0.52), Color(red: 0.25, green: 0.18, blue: 0.34)]
        ]
        let hash = abs(seed.hashValue)
        return palettes[hash % palettes.count]
    }
}
