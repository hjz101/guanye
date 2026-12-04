import AVFoundation
import SwiftUI

/// Tactile floating frosted-glass audio bar displayed at the bottom of ReaderView during TTS playback.
struct TTSControlBar: View {
    @Bindable var player: TTSPlayer
    let onPreviousChapter: () -> Void
    let onNextChapter: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            // Currently spoken excerpt
            HStack(spacing: 8) {
                Image(systemName: player.isPlaying ? "waveform" : "headphones")
                    .font(.caption)
                    .foregroundStyle(Color(red: 0.72, green: 0.24, blue: 0.17))

                Text(player.currentExcerpt.isEmpty ? "准备朗读..." : player.currentExcerpt)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                Spacer()

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            // Transport controls
            HStack(spacing: 22) {
                Button(action: onPreviousChapter) {
                    Image(systemName: "backward.end.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(Color(red: 0.72, green: 0.24, blue: 0.17))
                }
                .buttonStyle(.plain)

                Button(action: onNextChapter) {
                    Image(systemName: "forward.end.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }

            // Speed, Voice, and Sleep Timer pills
            HStack(spacing: 10) {
                Menu {
                    Button("0.7x 舒缓") { player.speechRate = Double(AVSpeechUtteranceDefaultSpeechRate) * 0.75 }
                    Button("1.0x 标准") { player.speechRate = Double(AVSpeechUtteranceDefaultSpeechRate) }
                    Button("1.2x 稍快") { player.speechRate = Double(AVSpeechUtteranceDefaultSpeechRate) * 1.12 }
                    Button("1.5x 快速") { player.speechRate = Double(AVSpeechUtteranceDefaultSpeechRate) * 1.24 }
                } label: {
                    Label(player.formattedRate, systemImage: "gauge.with.dots.needle.50percent")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.quaternary, in: Capsule())
                }

                Menu {
                    Button("系统默认中文") { player.selectedVoiceIdentifier = "" }
                    ForEach(player.availableVoices.prefix(12)) { voice in
                        Button("\(voice.name)（\(voice.qualityLabel)）") {
                            player.selectedVoiceIdentifier = voice.id
                        }
                    }
                } label: {
                    Label("音色", systemImage: "person.wave.2")
                        .font(.caption2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.quaternary, in: Capsule())
                }

                Spacer()

                Menu {
                    Button("关闭定时") { player.setSleepTimer(minutes: nil) }
                    Button("15 分钟后停止") { player.setSleepTimer(minutes: 15) }
                    Button("30 分钟后停止") { player.setSleepTimer(minutes: 30) }
                    Button("45 分钟后停止") { player.setSleepTimer(minutes: 45) }
                    Button("60 分钟后停止") { player.setSleepTimer(minutes: 60) }
                } label: {
                    Label(player.formattedSleepRemaining ?? "定时", systemImage: "moon.zzz")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            player.sleepSecondsRemaining != nil
                                ? Color(red: 0.72, green: 0.24, blue: 0.17).opacity(0.18)
                                : Color.primary.opacity(0.08),
                            in: Capsule()
                        )
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}
