import Synchronization
import Testing
@testable import DelosUI

@MainActor @Suite struct ScreenshotMotionTests {
    private final class Sounds: CueSoundPlaying, Sendable {
        let cues = Mutex<[Cue]>([])
        func play(_ cue: Cue) { cues.withLock { $0.append(cue) } }
    }

    @Test func captureAnnouncesOnceAndMissingPictureNeverClaimsSaved() async {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        let screenshot = StreamScreenshot()
        await withCheckedContinuation { continuation in
            screenshot.capture(feedback: feedback) { continuation.resume() }
            screenshot.capture(feedback: feedback) { Issue.record("A busy capture must not start twice") }
            #expect(screenshot.busy)
        }
        #expect(screenshot.shot == 1)
        #expect(!screenshot.busy)
        #expect(!screenshot.saved)
        #expect(sounds.cues.withLock { $0 } == [.screenshot])
    }

    @Test func pillPulseUsesTheCaptureKeyframes() {
        #expect(StreamCamera.pulse(0) == 1)
        #expect(abs(StreamCamera.pulse(0.094) - 0.93) < 0.000001)
        #expect(abs(StreamCamera.pulse(0.286) - 1.07) < 0.000001)
        #expect(StreamCamera.pulse(0.52) == 1)
        #expect(StreamCamera.pulse(5) == 1)
    }

    @Test func waveFrontIsContinuousAndReachesEveryCorner() {
        #expect(ScreenshotEffect.front(0) == 0)
        #expect(abs(ScreenshotEffect.front(0.2) - 0.38) < 0.000001)
        #expect(ScreenshotEffect.front(1) == 1)
        var previous = 0.0
        for step in 0...100 {
            let progress = ScreenshotEffect.front(Double(step) / 100)
            #expect(progress >= previous)
            previous = progress
        }
    }
}
