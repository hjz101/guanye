import SwiftData
import SwiftUI

/// Dedicated secondary iPadOS WindowGroup scene (`id: "book-reader"`) allowing users
/// to open a second book in Stage Manager / Split View alongside the main library window.
struct BookWindowReaderScene: View {
    static let windowID = "book-reader"

    let bookID: UUID?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]

    private var resolvedBook: Book? {
        guard let bookID else { return nil }
        return books.first(where: { $0.id == bookID })
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        Group {
            if let book = resolvedBook {
                if book.isMangaBook {
                    MangaReaderView(book: book)
                        .id(book.id)
                } else if book.isVideoBook {
                    VideoPlayerView(book: book)
                        .id(book.id)
                } else {
                    ReaderView(book: book)
                        .id(book.id)
                }
            } else {
                ZStack {
                    StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: "book.pages")
                            .font(.system(size: 40))
                            .foregroundStyle(palette.accent)
                        Text("未找到对应书籍")
                            .font(.headline)
                            .foregroundStyle(palette.inkPrimary)
                        Text("该书籍可能已被移出书架，可关闭此窗口回到主书架。")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                            .multilineTextAlignment(.center)
                        Button("关闭窗口") {
                            dismissWindow()
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                    .padding(32)
                }
            }
        }
        .studyPrivacyProtected()
    }
}
