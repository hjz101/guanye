import SwiftUI

struct ReaderSettingsSheet: View {
    @Environment(ReaderSettingsStore.self) private var settings
    let onTypographyChanged: () -> Void

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                Section("主题背景") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ReaderTheme.allCases) { theme in
                                Button {
                                    settings.theme = theme
                                    onTypographyChanged()
                                } label: {
                                    VStack(spacing: 6) {
                                        Circle()
                                            .fill(theme.backgroundColor)
                                            .frame(width: 40, height: 40)
                                            .overlay(
                                                Circle().strokeBorder(
                                                    settings.theme == theme ? Color.accentColor : Color.secondary.opacity(0.35),
                                                    lineWidth: settings.theme == theme ? 2.5 : 1
                                                )
                                            )
                                        Text(theme.displayName)
                                            .font(.caption2)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("翻页模式") {
                    Picker("翻页方式", selection: $settings.pageTurnMode) {
                        ForEach(PageTurnMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("字体与排版") {
                    Picker("字体", selection: $settings.fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { font in
                            Text(font.displayName).tag(font)
                        }
                    }
                    .onChange(of: settings.fontFamily) { _, _ in onTypographyChanged() }

                    VStack(alignment: .leading) {
                        LabeledContent("字号", value: "\(Int(settings.fontSize)) pt")
                        Slider(value: $settings.fontSize, in: 14...30, step: 1)
                            .onChange(of: settings.fontSize) { _, _ in onTypographyChanged() }
                    }

                    VStack(alignment: .leading) {
                        LabeledContent("行距", value: "\(Int(settings.lineSpacing)) pt")
                        Slider(value: $settings.lineSpacing, in: 4...22, step: 1)
                            .onChange(of: settings.lineSpacing) { _, _ in onTypographyChanged() }
                    }

                    VStack(alignment: .leading) {
                        LabeledContent("页边距", value: "\(Int(settings.horizontalMargin)) pt")
                        Slider(value: $settings.horizontalMargin, in: 12...36, step: 2)
                            .onChange(of: settings.horizontalMargin) { _, _ in onTypographyChanged() }
                    }
                }
            }
            .navigationTitle("阅读排版")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
