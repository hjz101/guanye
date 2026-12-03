import SwiftUI

struct MainTabView: View {
    var body: some View {
        TabView {
            Tab("书架", systemImage: "books.vertical.fill") {
                BookshelfView()
            }

            Tab("发现", systemImage: "magnifyingglass") {
                NavigationStack {
                    ContentUnavailableView(
                        "在线搜索与书源即将接入",
                        systemImage: "globe",
                        description: Text("Milestone 2 将接入自有后端 API，Milestone 3 将接入开源书源 3.0 引擎。")
                    )
                    .navigationTitle("发现")
                }
            }

            Tab("设置", systemImage: "gearshape") {
                NavigationStack {
                    List {
                        Section("阅读偏好") {
                            Text("在阅读页点击屏幕中央即可调节字号、行距、字体、主题与翻页模式。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Section("内容源") {
                            LabeledContent("本地导入", value: "TXT / EPUB 已启用")
                            LabeledContent("自有后端 API", value: "待配置")
                            LabeledContent("开源书源 3.0", value: "待接入")
                        }
                    }
                    .navigationTitle("设置")
                }
            }
        }
    }
}
