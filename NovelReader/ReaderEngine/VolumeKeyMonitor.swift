import AVFoundation
import MediaPlayer
import UIKit

/// Listens to hardware volume button presses via AVAudioSession outputVolume KVO
/// while suppressing the system HUD using an offscreen MPVolumeView slider reset.
/// Automatically yields to normal volume control whenever TTS audio is playing.
@MainActor
final class VolumeKeyMonitor: NSObject {
    private var observation: NSKeyValueObservation?
    private var hiddenVolumeView: MPVolumeView?
    private nonisolated(unsafe) weak var attachedVolumeView: MPVolumeView?
    private var baselineVolume: Float = 0.5
    private var isResetting = false
    private var isActive = false

    var onVolumeUp: (() -> Void)?
    var onVolumeDown: (() -> Void)?

    private static var audioSessionQueue: DispatchQueue { TTSAudioSession.sharedQueue }

    deinit {
        let view = attachedVolumeView
        if Thread.isMainThread {
            MainActor.assumeIsolated { view?.removeFromSuperview() }
        } else if let view {
            DispatchQueue.main.async { view.removeFromSuperview() }
        }
    }

    func start() {
        guard !isActive else { return }
        isActive = true

        installHiddenVolumeView()

        Self.audioSessionQueue.async { [weak self] in
            let session = AVAudioSession.sharedInstance()
            // Never downgrade the category while TTS owns the session (.playback).
            if session.category != .playback {
                try? session.setCategory(.ambient, options: [.mixWithOthers])
                try? session.setActive(true)
            }
            let current = session.outputVolume

            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                // Quantize clamp bounds to 1/16th iOS hardware volume steps (`0.125...0.875`)
                let clamped = min(max(current, 0.125), 0.875)
                self.baselineVolume = clamped
                if abs(current - clamped) > 0.01 {
                    self.isResetting = true
                    self.setSystemVolume(clamped)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                        guard let self, self.isActive else { return }
                        let settled = AVAudioSession.sharedInstance().outputVolume
                        if settled >= 0.06 && settled <= 0.94 {
                            self.baselineVolume = settled
                        } else {
                            self.setSystemVolume(clamped)
                        }
                        self.isResetting = false
                    }
                }
                self.observation = Self.observeOutputVolume(monitor: self)
            }
        }
    }

    private nonisolated static func observeOutputVolume(monitor: VolumeKeyMonitor) -> NSKeyValueObservation {
        AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new, .old]) { [weak monitor] _, change in
            guard let newVal = change.newValue else { return }
            Task { @MainActor [weak monitor] in
                monitor?.handleVolumeChange(to: newVal)
            }
        }
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        observation?.invalidate()
        observation = nil
        isResetting = false
        hiddenVolumeView?.removeFromSuperview()
        hiddenVolumeView = nil
        attachedVolumeView = nil
    }

    private func handleVolumeChange(to newValue: Float) {
        guard isActive, !isResetting, UIApplication.shared.applicationState == .active else { return }
        let delta = newValue - baselineVolume
        guard abs(delta) > 0.005 else { return }

        if delta > 0 {
            onVolumeUp?()
        } else {
            onVolumeDown?()
        }

        // Restore baseline volume silently so repeated button presses keep firing
        isResetting = true
        setSystemVolume(baselineVolume)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.isResetting = false
        }
    }

    private func installHiddenVolumeView() {
        guard hiddenVolumeView == nil,
              let windowScene = WindowSceneResolver.activeWindowScene(),
              let window = windowScene.windows.first(where: \.isKeyWindow) ?? windowScene.windows.first else {
            return
        }
        let volView = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        volView.alpha = 0.001
        window.addSubview(volView)
        hiddenVolumeView = volView
        attachedVolumeView = volView
    }

    private func setSystemVolume(_ value: Float) {
        guard let slider = hiddenVolumeView?.subviews.compactMap({ $0 as? UISlider }).first else {
            return
        }
        slider.value = value
    }
}
