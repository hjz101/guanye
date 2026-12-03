import SwiftUI

struct MainTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @State private var uiBridge = LegadoUIBridge.shared

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    var body: some View {
        TabView {
            Tab("书架", systemImage: "books.vertical.fill") {
                BookshelfView()
            }

            Tab("发现", systemImage: "magnifyingglass") {
                DiscoverView()
            }

            Tab("设置", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .tint(palette.accent)
        .overlay(alignment: .bottom) {
            if let toast = uiBridge.toastMessage {
                Text(toast)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(radius: 8)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: uiBridge.toastMessage)
        .sheet(item: $uiBridge.activeBrowserRequest) { req in
            LegadoWebViewSheet(request: req) { result in
                uiBridge.finishBrowser(result: result)
            }
        }
    }
}
