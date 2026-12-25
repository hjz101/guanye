import SwiftUI

extension AudiobookPlayerView {
    // MARK: - Speed Picker Sheet

    var speedPickerSheet: some View {
        let presets: [Double] = [0.7, 0.9, 1.0, 1.2, 1.5, 1.8]
        return VStack(spacing: 18) {
            HStack {
                Text("朗读语速")
                    .font(.bookSerif(size: 18, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(player.formattedRate)
                    .font(.title3.monospacedDigit().weight(.bold))
                    .foregroundStyle(palette.accent)
            }

            AudiobookDeferredStepSlider(
                committedValue: player.rateMultiplier,
                range: 0.5...2.0,
                step: 0.05,
                accent: palette.accent
            ) { committed in
                player.rateMultiplier = (committed * 20).rounded() / 20
            }

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { val in
                    let selected = abs(player.rateMultiplier - val) < 0.03
                    Button {
                        player.rateMultiplier = val
                    } label: {
                        Text(String(format: "%.1fx", val))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selected ? palette.accent : palette.cardElevated)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle(isOn: Binding(
                get: { player.perBookRateEnabled },
                set: { player.perBookRateEnabled = $0 }
            )) {
                Text("按每本书独立记忆倍速")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
            }
            .tint(palette.accent)
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .studyCanvas(palette)
    }

    // MARK: - Audio Enhancements Sheet (Skip Intro/Outro + Vocal Boost + Offline Cache)

    var audioEnhancementsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("有声播放增强")
                    .font(.bookSerif(size: 19, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)

                // AirPlay / Audio Output Device Picker (moved from top bar to keep player chrome uncluttered)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("投屏与音频输出")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("切换蓝牙耳机、HomePod 或 AirPlay 扬声器")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    AirPlayRoutePickerButton(
                        tintColor: UIColor(palette.inkPrimary),
                        activeTintColor: UIColor(palette.accent)
                    )
                    .frame(width: 40, height: 40)
                    .background(palette.cardElevated, in: Circle())
                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                    .accessibilityLabel("切换音频输出设备")
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                if player.isAudioStreamMode {
                    AudiobookSpeechSubtitleCard(player: player, palette: palette)
                }

                // Bilingual Shadowing Mode Card
                VStack(alignment: .leading, spacing: 10) {
                    let shadowStore = TTSShadowingStore.shared
                    HStack {
                        Text("双语「影子跟读」磨耳朵")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        if shadowStore.isWaitingForRepeatPause {
                            Text("跟读留白中")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accent, in: Capsule())
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(TTSShadowingMode.allCases) { mode in
                            let selected = shadowStore.mode == mode
                            Button {
                                shadowStore.mode = mode
                            } label: {
                                Text(mode.displayName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(
                                        selected ? palette.primaryButtonBg : palette.cardElevated,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text(shadowStore.mode.subtitle)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)

                    if shadowStore.mode != .off {
                        Divider().opacity(0.35)
                        HStack {
                            Text("每段复读遍数")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Stepper(
                                "\(shadowStore.repeatCount) 遍",
                                value: Binding(
                                    get: { shadowStore.repeatCount },
                                    set: { shadowStore.repeatCount = $0 }
                                ),
                                in: 1...3
                            )
                            .labelsHidden()
                            Text("\(shadowStore.repeatCount) 遍")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }

                    if shadowStore.mode == .pauseForRepeat {
                        HStack {
                            Text("跟读留白倍率")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Text(String(format: "%.1fx", shadowStore.pauseFactor))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                        Slider(
                            value: Binding(
                                get: { shadowStore.pauseFactor },
                                set: { shadowStore.pauseFactor = $0 }
                            ),
                            in: 0.6...2.0,
                            step: 0.1
                        )
                        .tint(palette.accent)
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // Smart Speed Silence Compression Card
                VStack(alignment: .leading, spacing: 10) {
                    let smartStore = AudiobookSkipAndSpeedStore.shared
                    Toggle(isOn: Binding(
                        get: { smartStore.smartSpeedEnabled },
                        set: { smartStore.smartSpeedEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Smart Speed 静音压缩")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                if smartStore.isCompressingSilence {
                                    Text("加速中")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.accent, in: Capsule())
                                }
                            }
                            Text("自动缩短人声停顿（-38 dBFS / 220ms），保持原音高")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)

                    HStack {
                        Label(smartStore.formattedSavedTime, systemImage: "timer")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Spacer()
                        if smartStore.savedSecondsTotal >= 1 {
                            Button("清零统计") {
                                smartStore.resetSavedStats()
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkMuted)
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // TTS Author PS / Promo Skip Card
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: Binding(
                        get: { player.skipAuthorNotesEnabled },
                        set: { player.skipAuthorNotesEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("朗读自动跳过作者 PS / 求票段")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text("正文保留不变，听书与 .m4b 导出自动略过章尾求月票、推书与 PS 附言")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                TTSPronunciationEntryCard(
                    palette: palette,
                    bookID: player.activeBook?.id,
                    bookTitle: player.activeBook?.title
                ) {
                    player.refreshForPronunciationRulesChange()
                }

                // Skip Intro / Outro Card (per book, 0...180s)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("自动跳过片头")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(player.currentBookSkipIntro == 0 ? "关闭" : "\(player.currentBookSkipIntro) 秒")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(player.currentBookSkipIntro > 0 ? palette.accent : palette.inkMuted)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(player.currentBookSkipIntro) },
                            set: { player.currentBookSkipIntro = Int($0.rounded()) }
                        ),
                        in: 0...180,
                        step: 5
                    )
                    .tint(palette.accent)

                    Divider().opacity(0.35)

                    HStack {
                        Text("自动跳过片尾")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(player.currentBookSkipOutro == 0 ? "关闭" : "\(player.currentBookSkipOutro) 秒")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(player.currentBookSkipOutro > 0 ? palette.accent : palette.inkMuted)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(player.currentBookSkipOutro) },
                            set: { player.currentBookSkipOutro = Int($0.rounded()) }
                        ),
                        in: 0...180,
                        step: 5
                    )
                    .tint(palette.accent)

                    Text("按每本书独立记忆（最高 180 秒），短剧集自动跳过保护防止越界。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // Skip Forward/Backward Step Picker (10s / 15s / 30s)
                VStack(alignment: .leading, spacing: 10) {
                    Text("快进 / 后退步长")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    HStack(spacing: 8) {
                        ForEach([10, 15, 30], id: \.self) { step in
                            let selected = player.audioSkipStepSeconds == step
                            Button {
                                player.audioSkipStepSeconds = step
                            } label: {
                                Text("\(step) 秒")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(
                                        selected ? palette.primaryButtonBg : palette.cardElevated,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // Audio Tone Preset (Standard / Voice Boost / Bedtime Soft)
                VStack(alignment: .leading, spacing: 10) {
                    Text("音色增强预设")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    HStack(spacing: 8) {
                        ForEach(AudioTonePreset.allCases) { preset in
                            let selected = player.audioTonePreset == preset
                            Button {
                                player.audioTonePreset = preset
                            } label: {
                                Text(preset.displayName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(
                                        selected ? palette.primaryButtonBg : palette.cardElevated,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(player.audioTonePreset.subtitle)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                // Online Episode Offline Cache (only for .legadoAudio)
                if player.activeBook?.sourceType == .legadoAudio {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("在线剧集离线缓存")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("已缓存 \(player.cachedEpisodeIndices.count) / \(player.chapters.count) 集")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }

                        if player.isCachingEpisodes {
                            HStack(spacing: 10) {
                                ProgressView(
                                    value: Double(player.episodeCacheCompleted),
                                    total: Double(max(1, player.episodeCacheTotal))
                                )
                                .tint(palette.accent)
                                Text("\(player.episodeCacheCompleted)/\(player.episodeCacheTotal)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                                Button("取消") {
                                    player.cancelBatchCacheEpisodes()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)
                            }
                        } else {
                            HStack(spacing: 10) {
                                Button {
                                    player.startBatchCacheEpisodes(limit: 10)
                                } label: {
                                    Text("缓存后 10 集")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(palette.primaryButtonBg, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    player.startBatchCacheEpisodes(limit: nil)
                                } label: {
                                    Text("缓存全部剩余")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text("播当前集时会自动静默预缓存下一集，缓存可在「设置 → 缓存与存储空间」统一清理。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)
                }
            }
            .padding(20)
        }
        .studyCanvas(palette)
    }

    // MARK: - Timestamped Audio Notes Sheet

    var audioNotesSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("声音时间点笔记")
                    .font(.bookSerif(size: 19, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(player.currentBookAudioNotes.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            // Quick Capture Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("\(player.currentChapterTitle) · \(player.formattedAudioCurrentTime)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    TextField("写一句此刻的想法（留空则仅打点）", text: $draftNoteText)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        player.addAudioNote(noteText: draftNoteText)
                        draftNoteText = ""
                    } label: {
                        Text("标记")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            if player.currentBookAudioNotes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark.slash")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text("尚未记录声音笔记")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                    Text("点击上方「标记」即可收藏当前集的时间点，随时一点回听。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(28)
            } else {
                List {
                    ForEach(player.currentBookAudioNotes) { note in
                        Button {
                            showAudioNotesSheet = false
                            player.jumpToAudioNote(note)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(note.chapterTitle)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(note.positionKind == .ttsParagraph ? "朗读第 \(note.charOffset + 1) 段"
                                         : (note.positionKind == nil && player.activeBook?.sourceType == .localTXT ? "待确认位置"
                                            : LocalAudioProvider.formatDuration(TimeInterval(max(0, note.charOffset)))))
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                Text(note.excerpt)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(3)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 16)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 5, leading: 18, bottom: 5, trailing: 18))
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                player.deleteAudioNote(note)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .studyCanvas(palette)
    }
}

/// Step slider that buffers thumb movement locally and commits side-effecting changes (like TTS synthesis restarts)
/// only when dragging ends, eliminating per-step stutter and redundant network cancellation storms.
struct AudiobookDeferredStepSlider: View {
    let committedValue: Double
    let range: ClosedRange<Double>
    let step: Double
    let accent: Color
    let onCommit: (Double) -> Void

    @State private var draftValue: Double
    @State private var isEditing = false

    init(
        committedValue: Double,
        range: ClosedRange<Double>,
        step: Double,
        accent: Color,
        onCommit: @escaping (Double) -> Void
    ) {
        self.committedValue = committedValue
        self.range = range
        self.step = step
        self.accent = accent
        self.onCommit = onCommit
        self._draftValue = State(initialValue: min(max(committedValue, range.lowerBound), range.upperBound))
    }

    var body: some View {
        Slider(value: $draftValue, in: range, step: step) { editing in
            isEditing = editing
            if !editing, abs(draftValue - committedValue) > 0.0001 {
                onCommit(draftValue)
            }
        }
        .tint(accent)
        .onChange(of: committedValue) { _, newValue in
            guard !isEditing else { return }
            draftValue = min(max(newValue, range.lowerBound), range.upperBound)
        }
    }
}
