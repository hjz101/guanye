import SwiftUI

/// Lightweight Liquid Glass capsule that surfaces after any non-sequential chapter jump
/// (TOC, in-book search, bookmark, foreshadowing, AI recap) so readers can return to their
/// previous chapter & offset in a single tap without losing their reading spot.
struct ReaderJumpBackCapsuleHostView: View {
    let origin: ReaderViewModel.ReaderJumpOrigin?
    let stackDepth: Int
    let revision: UInt64
    let palette: AppSkinPalette
    let isHUDVisible: Bool
    let isSuppressed: Bool
    let onJumpBack: () -> Void
    let onDismiss: () -> Void

    @State private var isAutoVisible = false
    @State private var hideTask: Task<Void, Never>? = nil

    private var shouldShow: Bool {
        guard origin != nil, !isSuppressed else { return false }
        return isHUDVisible || isAutoVisible
    }

    var body: some View {
        VStack {
            Spacer()
            if shouldShow, let origin {
                HStack(spacing: 0) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onJumpBack()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.caption.weight(.bold))
                            Text(capsuleTitle(for: origin))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if stackDepth > 1 {
                                Text("\(stackDepth)")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(palette.accent, in: Capsule())
                            }
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider()
                        .frame(height: 16)
                        .opacity(0.3)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        hideTask?.cancel()
                        isAutoVisible = false
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭返回原位提示")
                }
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                .padding(.horizontal, 18)
                .padding(.bottom, isHUDVisible ? 104 : 44)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .animation(AppMotion.snappy, value: shouldShow)
        .onChange(of: revision) { _, _ in
            scheduleAutoVisibility()
        }
        .onDisappear {
            hideTask?.cancel()
            hideTask = nil
        }
    }

    private func capsuleTitle(for origin: ReaderViewModel.ReaderJumpOrigin) -> String {
        let trimmed = origin.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.count <= 14 {
            return "回到 \(trimmed)"
        }
        return "回到第 \(origin.chapterIndex + 1) 章"
    }

    private func scheduleAutoVisibility() {
        hideTask?.cancel()
        guard origin != nil else {
            isAutoVisible = false
            return
        }
        isAutoVisible = true
        hideTask = Task {
            try? await Task.sleep(for: .seconds(14))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                isAutoVisible = false
            }
        }
    }
}
