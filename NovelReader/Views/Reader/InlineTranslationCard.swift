import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// Inline bilingual translation / Classical Chinese gloss overlay card shown directly over the reader
/// without interrupting reading flow. Uses Apple's offline `Translation` sheet on iOS 18+ when available,
/// with an offline Classical Chinese gloss helper and 1-tap AI deep translation handoff.
struct InlineTranslationCard: View {
    let sourceText: String
    let palette: AppSkinPalette
    let onRequestAITranslation: (String) -> Void
    let onDismiss: () -> Void

    @State private var showSystemTranslation = false

    private var classicalGlosses: [(term: String, meaning: String)] {
        Self.extractClassicalGlosses(in: sourceText)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "translate")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("内联译文与文言直译")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 28, height: 28)
                            .background(palette.cardElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Text(sourceText)
                    .font(.bookSerif(size: 14))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(4)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !classicalGlosses.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("离线文言 / 虚词速注")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(classicalGlosses, id: \.term) { item in
                                    HStack(spacing: 4) {
                                        Text(item.term)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(palette.accent)
                                        Text(item.meaning)
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(palette.cardElevated, in: Capsule())
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 10) {
                    #if canImport(Translation)
                    if #available(iOS 18.0, *) {
                        Button {
                            showSystemTranslation = true
                        } label: {
                            Label("系统离线直译", systemImage: "character.bubble.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .translationPresentation(isPresented: $showSystemTranslation, text: sourceText)
                    }
                    #endif

                    Button {
                        onRequestAITranslation("请将以下段落直译为流畅的白话中文，并简明解释其中的典故或难点：\n\n\(sourceText)")
                    } label: {
                        Label("AI 深度白话译解", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private static let classicalDictionary: [(String, String)] = [
        ("须臾", "片刻、一会儿"),
        ("俄顷", "不久、转眼间"),
        ("未尝", "不曾、从未"),
        ("何如", "怎么样"),
        ("盖因", "大概因为"),
        ("是以", "因此、所以"),
        ("无乃", "恐怕、莫非"),
        ("岂非", "难道不是"),
        ("庶几", "差不多、也许可以"),
        ("骤然", "突然、猛然"),
        ("蓦然", "忽然、猛地"),
        ("颔首", "点头表示同意"),
        ("哂笑", "微笑或略带讥讽地笑"),
        ("怫然", "发怒的样子"),
        ("凛然", "严肃可敬、令人敬畏"),
        ("惘然", "失意、若有所失"),
        ("迥异", "相差很远"),
        ("掣肘", "牵制、阻挠"),
        ("觊觎", "非分企图、暗中谋取"),
        ("掣剑", "拔剑"),
        ("稽首", "古代跪拜大礼"),
        ("揖礼", "拱手行礼")
    ]

    private static func extractClassicalGlosses(in text: String) -> [(term: String, meaning: String)] {
        classicalDictionary.filter { text.contains($0.0) }
    }
}
