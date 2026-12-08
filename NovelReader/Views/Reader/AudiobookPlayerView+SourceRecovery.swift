import SwiftUI

extension AudiobookPlayerView {
    var canSwitchAudioSource: Bool {
        guard let book = player.activeBook, book.sourceType.isLegadoBacked else { return false }
        return player.isAudioStreamMode || book.resolvedMediaCategory == .audio
    }

    var sourceRecoveryMenu: some View {
        Menu {
            if canSwitchAudioSource {
                Button("换源", systemImage: "arrow.triangle.2.circlepath") {
                    showSourceSwitch = true
                }
                .disabled(player.isPrivacyLocked || appPrivacyLocked)
            }
            if !uiBridge.recentLogs.isEmpty {
                Button("最近解析日志", systemImage: "text.magnifyingglass") { showParsingLogs = true }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("换源与解析日志")
    }

    var parsingLogsSheet: some View {
        NavigationStack {
            List(Array(uiBridge.recentLogs.suffix(30).enumerated()), id: \.offset) { _, log in
                Text(log)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.inkSecondary)
                    .textSelection(.enabled)
                    .studyListRow(palette)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("最近解析日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showParsingLogs = false }.foregroundStyle(palette.inkPrimary)
                }
            }
        }
        .tint(palette.accent)
    }
}
