import Foundation
import Testing
@testable import NovelReader

@Suite("AudioSmartSpeedAndSkip")
struct AudioSmartSpeedTests {
    @Test("RMS dBFS distinguishes silence from active speech")
    func rmsDBFSCalculation() {
        let silent = [Float](repeating: 0.001, count: 256)
        let loud = [Float](repeating: 0.5, count: 256)
        #expect(AudioSmartSpeedAnalyzer.rmsDBFS(samples: silent) < AudioSmartSpeedAnalyzer.silenceThresholdDBFS)
        #expect(AudioSmartSpeedAnalyzer.rmsDBFS(samples: loud) > AudioSmartSpeedAnalyzer.silenceThresholdDBFS)
        #expect(AudioSmartSpeedAnalyzer.rmsDBFS(samples: []) == -100.0)
    }

    @Test("Smart speed state machine accelerates only after 220ms silence and snaps back on speech")
    func stateMachineTransitions() {
        var sm = SmartSpeedStateMachine()
        let r1 = sm.step(levelDBFS: -50, frameDuration: 0.15, baseRate: 1.0)
        #expect(r1 == 1.0)
        #expect(sm.isCompressing == false)

        let r2 = sm.step(levelDBFS: -50, frameDuration: 0.10, baseRate: 1.0)
        #expect(r2 > 1.5 && r2 <= 2.6)
        #expect(sm.isCompressing == true)

        let r3 = sm.step(levelDBFS: -20, frameDuration: 0.05, baseRate: 1.0)
        #expect(r3 == 1.0)
        #expect(sm.isCompressing == false)
    }

    @Test("Accelerated rate is capped at 2.6x and saved seconds are positive")
    func rateCapAndSavedTime() {
        #expect(AudioSmartSpeedAnalyzer.acceleratedRate(baseRate: 2.0) == 2.6)
        #expect(AudioSmartSpeedAnalyzer.acceleratedRate(baseRate: 1.0) == 1.65)
        let saved = AudioSmartSpeedAnalyzer.computeSavedSeconds(elapsedWallSeconds: 1.0, baseRate: 1.0, effectiveRate: 1.65)
        #expect(saved > 0.6 && saved < 0.7)
    }

    @Test("Short episode protection prevents intro/outro skip overrun")
    func shortEpisodeProtection() {
        #expect(AudioSmartSpeedAnalyzer.safeSkipIntro(configuredSeconds: 120, episodeDuration: 90) == 0)
        #expect(AudioSmartSpeedAnalyzer.safeSkipIntro(configuredSeconds: 120, episodeDuration: 600) == 120)
        #expect(AudioSmartSpeedAnalyzer.safeSkipIntro(configuredSeconds: 250, episodeDuration: 600) == 180)

        #expect(AudioSmartSpeedAnalyzer.shouldTriggerSkipOutro(currentTime: 50, episodeDuration: 60, skipIntro: 30, skipOutro: 30) == false)
        #expect(AudioSmartSpeedAnalyzer.shouldTriggerSkipOutro(currentTime: 575, episodeDuration: 600, skipIntro: 30, skipOutro: 30) == true)
    }
}
