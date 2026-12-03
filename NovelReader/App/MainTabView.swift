import SwiftUI

struct MainTabView: View {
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
    }
}
