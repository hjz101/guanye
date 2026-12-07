import SwiftUI

/// Full-screen gallery for an EPUB chapter's inline illustrations, with tap-to-zoom.
struct EPUBIllustrationGallery: View {
    let urls: [URL]
    let chapterTitle: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @State private var selected = 0
    @State private var zoomed = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                if urls.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundStyle(palette.inkMuted)
                        Text("本章没有可显示的插图")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                    }
                } else {
                    TabView(selection: $selected) {
                        ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                            ZoomableImageView(url: url, zoomed: $zoomed)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .onChange(of: selected) { _, _ in zoomed = false }
                }
            }
            .navigationTitle("本章插图 · \(chapterTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !urls.isEmpty {
                        Text("\(selected + 1) / \(urls.count)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.foregroundStyle(palette.accent)
                }
            }
        }
    }
}

/// Loads a local image and toggles between fit and zoomed scale on tap.
private struct ZoomableImageView: View {
    let url: URL
    @Binding var zoomed: Bool

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoomed ? 2.2 : 1.0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gesture(
                        TapGesture().onEnded { withAnimation(.easeInOut(duration: 0.2)) { zoomed.toggle() } }
                    )
                    .gesture(
                        MagnificationGesture()
                            .onEnded { value in
                                withAnimation(.easeInOut(duration: 0.2)) { zoomed = value > 1.2 }
                            }
                    )
            } else {
                ProgressView()
            }
        }
        .padding(16)
        .task(id: url) {
            image = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as UIImage? }
                return UIImage(data: data)
            }.value
        }
    }
}
