import CryptoKit
import Foundation
import Testing
@testable import DelosUI

@Suite struct WelcomeIntroTests {
    @Test func soundIsTheClockIncludingStartupStalls() {
        #expect(IntroTimeline.advance(0, heard: 0, frameMs: 5000) == 0)
        #expect(IntroTimeline.advance(0, heard: 100, frameMs: 5000) == 0)
        #expect(IntroTimeline.advance(0, heard: 7200, frameMs: 1) == IntroTimeline.shock)
        #expect(IntroTimeline.advance(6850, heard: 7100, frameMs: 1000) == 6850)
        #expect(IntroTimeline.advance(6850, heard: 7300, frameMs: 1) == 6950)
    }

    @Test func silentFramesAndTheAudioTailNeverSkipTheFilm() {
        #expect(IntroTimeline.advance(0, heard: nil, frameMs: 5000) == 50)
        #expect(IntroTimeline.advance(1000, heard: nil, frameMs: 16) == 1016)
        #expect(IntroTimeline.advance(10600, heard: nil, frameMs: 5000) == 10650)
    }

    @Test func theOriginalTimelineAndWaveAreContinuous() {
        #expect(IntroTimeline.ring == 3800)
        #expect(IntroTimeline.shock == 6850)
        #expect(IntroTimeline.moon == 7100)
        #expect(IntroTimeline.halo == 7350)
        #expect(IntroTimeline.kicker == 7750)
        #expect(IntroTimeline.wordmark == 7950)
        #expect(IntroTimeline.tagline == 8750)
        #expect(IntroTimeline.prompt == 9350)
        #expect(IntroTimeline.end == 10600)
        #expect(IntroTimeline.front(0) == 0)
        #expect(abs(IntroTimeline.front(0.2) - 0.38) < 0.000001)
        #expect(IntroTimeline.front(1) == 1)
        var last = 0.0
        for step in 0...100 {
            let value = IntroTimeline.front(Double(step) / 100)
            #expect(value >= last)
            last = value
        }
        #expect(IntroTimeline.bump(0) == 1)
        #expect(abs(IntroTimeline.bump(6850) - 0.88) < 0.000001)
        #expect(IntroTimeline.bump(7850) == 1)
        #expect(IntroTimeline.progress(10600, IntroTimeline.prompt) == 1)
    }

    @MainActor @Test func anExistingInstallSeesTheIntroOnlyUntilItCompletes() throws {
        let suite = "WelcomeIntroTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(WelcomeIntroStore.needsIntro(defaults))
        WelcomeIntroStore.complete(defaults)
        #expect(!WelcomeIntroStore.needsIntro(defaults))
        #expect(defaults.integer(forKey: WelcomeIntroStore.key) == WelcomeIntroStore.version)
    }

    @MainActor @Test func disabledInterfaceSoundsDoNotStartTheTrack() {
        let playback = IntroPlayback()
        #expect(!playback.play(enabled: false))
        #expect(playback.positionMs() == nil)
        playback.stop()
    }

    @Test func theOwnersTrackIsBundledByteForByte() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/DelosUI/Resources/Sounds/intro_fx.wav")
        let data = try Data(contentsOf: url)
        let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(checksum == "b1ba78bd7b0de44cc100fdb7159856c7185951c56ccebe9487e89d9c8fc6371d")
    }
}
