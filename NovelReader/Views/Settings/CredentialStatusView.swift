import SwiftUI

struct CredentialStatusView: View {
    let state: CredentialState
    let palette: AppSkinPalette
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(state.message)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .failure = state {
                Button("重试", action: retry)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
            }
        }
    }
}
