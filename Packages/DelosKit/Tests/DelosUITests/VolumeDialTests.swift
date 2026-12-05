import Foundation
import Testing
@testable import DelosUI

/// The hardware volume keys' dial (DELOS for Android `VolumeDial.kt`, `VolumeHud.android.kt`, STREAM_MENU §1.7).
@MainActor @Suite struct VolumeDialTests {
    @Test func theOutputsIconFollowsTheRoute() {
        #expect(VolumeRoute.of(port: "Speaker") == .speaker)
        #expect(VolumeRoute.of(port: "Receiver") == .speaker)
        #expect(VolumeRoute.of(port: nil) == .speaker)
        #expect(VolumeRoute.of(port: "BluetoothA2DPOutput") == .bluetooth)
        #expect(VolumeRoute.of(port: "BluetoothLE") == .bluetooth)
        #expect(VolumeRoute.of(port: "Headphones") == .wired)
        #expect(VolumeRoute.of(port: "USBAudio") == .wired)
    }

    @Test func theDialShowsThePercentageOfTheSystemVolume() {
        #expect(VolumeDialModel.percent(0) == 0)
        #expect(VolumeDialModel.percent(0.0625) == 6)
        #expect(VolumeDialModel.percent(0.5) == 50)
        #expect(VolumeDialModel.percent(1.2) == 100)
    }

    @Test func aChangeShowsTheDialFromTheLevelBeforeAndRemovesItAfterItsExit() async throws {
        let model = VolumeDialModel(hold: .milliseconds(50))
        #expect(!model.visible)
        model.changed(to: 0.5, route: .bluetooth)
        #expect(model.visible)
        #expect(model.motion?.leaving == false)
        #expect(model.level == 0.5)
        #expect(model.route == .bluetooth)
        // A second key while it shows keeps the ring's start and the dial
        model.changed(to: 0.5625, route: .bluetooth)
        #expect(model.initialLevel == 0)
        // Leaving after the hold, gone after the 240 ms exit (the main actor may be busy with other tests: wait up to 5 s)
        for _ in 0..<100 where model.visible { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.visible)
        #expect(model.motion?.leaving ?? true)
        for _ in 0..<100 where model.motion != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.motion == nil)
        #expect(!model.moving)
    }

    @Test func theEntranceFadesIn280MsAndRises16PxIn620Ms() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let enter = VolumeDialMotion(leaving: false, from: VolumeDialMotion.hidden, start: start)
        func at(_ ms: Double) -> VolumeDialMotion.Frame { enter.frame(at: start.addingTimeInterval(ms / 1000)) }
        #expect(at(0) == VolumeDialMotion.Frame(opacity: 0, drop: 16))
        #expect(at(280).opacity == 1)
        #expect(at(280).drop > 0)
        #expect(at(620) == VolumeDialMotion.shown)
        #expect(enter.duration == 620)
    }

    /// The owner's iPad: the exit dropped the dial 16 px in one frame and only then faded it out. It sinks and fades
    /// together from where it is drawn, ease-in, over 240 ms.
    @Test func theExitSinks16PxAndFadesTogetherWithoutAJump() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let exit = VolumeDialMotion(leaving: true, from: VolumeDialMotion.shown, start: start)
        func at(_ ms: Double) -> VolumeDialMotion.Frame { exit.frame(at: start.addingTimeInterval(ms / 1000)) }
        #expect(at(0) == VolumeDialMotion.shown)
        #expect(at(240) == VolumeDialMotion.hidden)
        #expect(exit.duration == 240)
        // Ease-in (.5, 0, .75, 0): half way it has gone a fifth of the way, opacity and offset in step
        let half = at(120)
        #expect(abs(half.opacity - (1 - Motion.easeIn(0.5))) < 1e-9)
        #expect(abs(half.drop - 16 * Motion.easeIn(0.5)) < 1e-9)
        #expect(half.drop < 4)
        // No frame of a 120 Hz display moves it more than 2.5 stage px or changes its opacity by more than 0.15
        var previous = at(0)
        for step in 1...29 {
            let frame = at(Double(step) * 240 / 29)
            #expect(frame.drop - previous.drop >= 0 && frame.drop - previous.drop < 2.5)
            #expect(previous.opacity - frame.opacity >= 0 && previous.opacity - frame.opacity < 0.15)
            previous = frame
        }
    }

    @Test func aKeyDuringTheExitBringsTheDialBackFromWhereItIs() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let exit = VolumeDialMotion(leaving: true, from: VolumeDialMotion.shown, start: start)
        let drawn = exit.frame(at: start.addingTimeInterval(0.2))
        let back = VolumeDialMotion(leaving: false, from: drawn, start: start.addingTimeInterval(0.2))
        #expect(back.frame(at: start.addingTimeInterval(0.2)) == drawn)
        #expect(back.frame(at: start.addingTimeInterval(0.82)) == VolumeDialMotion.shown)
    }

    /// The owner's iPad: the dial showed by itself when a PlayStation stream set up its audio session.
    @Test func onlyAVolumeKeyShowsTheDialNotTheStreamsAudioSession() {
        let model = VolumeDialModel()
        let shell = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeDefault", options: 1,
                                       output: "Speaker")
        let playStation = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayAndRecord", mode: "AVAudioSessionModeVoiceChat",
                                             options: 9, output: "Speaker")
        let t0 = ContinuousClock.now
        func at(_ ms: Int) -> ContinuousClock.Instant { t0 + .milliseconds(ms) }
        // The shell sets up its session at launch: its volume is the baseline
        model.reported(0.5, setup: shell, lastChange: at(0), at: at(0))
        #expect(!model.visible)
        // The stream sets the category and activates the session: its volume, during and after the change
        model.reported(0.75, setup: playStation, lastChange: at(1000), at: at(1000))
        model.reported(0.8125, setup: playStation, lastChange: at(1000), at: at(1200))
        #expect(!model.visible)
        #expect(model.level == 0.8125)
        // The same volume reported again shows nothing
        model.reported(0.8125, setup: playStation, lastChange: at(1000), at: at(3000))
        #expect(!model.visible)
        // A route change by the system (a speaker override, headphones) and its volume
        model.sessionChanged(at: at(4000))
        model.reported(0.5, setup: playStation, lastChange: at(1000), at: at(4300))
        #expect(!model.visible)
        // A volume key in the stream: the dial, starting from the stream's volume
        model.reported(0.5625, setup: playStation, lastChange: at(1000), at: at(5000))
        #expect(model.visible)
        #expect(model.level == 0.5625)
        #expect(model.initialLevel == 0.5)
    }

    /// iOS may report the volume of a new setup (the voice-chat category) later than half a second after the change, up to
    /// ``AudioSessionChanges/newSetupSettle``: not a key either.
    @Test func aLateReportOfANewSetupsVolumeDoesNotShowTheDial() {
        let model = VolumeDialModel()
        let shell = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeDefault", options: 1,
                                       output: "Speaker")
        let playStation = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayAndRecord", mode: "AVAudioSessionModeVoiceChat",
                                             options: 9, output: "Speaker")
        let t0 = ContinuousClock.now
        model.reported(0.5, setup: shell, lastChange: t0, at: t0)
        model.reported(0.75, setup: playStation, lastChange: t0 + .seconds(10), at: t0 + .milliseconds(11_500))
        #expect(!model.visible)
        #expect(model.level == 0.75)
    }

    /// The owner's iPad: the dial showed only at the second press. The interface sounds and the stream set their session
    /// without moving the volume, so iOS reported nothing then, and the first key's report came with a setup the dial had
    /// not seen yet: it was taken for that setup's own volume.
    @Test func theFirstKeyAfterTheSessionChangedQuietlyShowsTheDial() {
        let launch = VolumeSessionSetup(category: "AVAudioSessionCategorySoloAmbient", mode: "AVAudioSessionModeDefault", options: 0,
                                        output: "Speaker")
        let shell = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeDefault", options: 1,
                                       output: "Speaker")
        let stream = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeMoviePlayback", options: 0,
                                        output: "Speaker")
        let t0 = ContinuousClock.now
        // The dial starts with the session as it is at launch; the interface sounds set theirs at 1 s, the first key is at 10 s
        let shellDial = VolumeDialModel()
        shellDial.reported(0.5, setup: launch, lastChange: t0, at: t0)
        #expect(!shellDial.visible)
        shellDial.reported(0.5625, setup: shell, lastChange: t0 + .seconds(1), at: t0 + .seconds(10))
        #expect(shellDial.visible)
        #expect(shellDial.level == 0.5625)
        // A stream starting at 20 s: its first key at 30 s
        let streamDial = VolumeDialModel()
        streamDial.reported(0.5, setup: shell, lastChange: t0, at: t0)
        streamDial.reported(0.4375, setup: stream, lastChange: t0 + .seconds(20), at: t0 + .seconds(30))
        #expect(streamDial.visible)
    }

    /// The owner's iPad: in a console stream the dial showed only at the second press. The stream's session setup ends
    /// with the session's own volume and setup as the baseline, so the first key starts from them; a late report of the
    /// new setup's volume is still not a key.
    @Test func theFirstKeyAfterAConsoleStreamSetsUpItsSessionShowsTheDial() {
        let shell = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeDefault", options: 1,
                                       output: "Speaker")
        let voice = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayAndRecord", mode: "AVAudioSessionModeVoiceChat",
                                       options: 9, output: "Speaker")
        let t0 = ContinuousClock.now
        let model = VolumeDialModel()
        model.reported(0.75, setup: shell, lastChange: t0, at: t0)
        // The stream's setup ends at 10 s with the voice-chat volume
        model.rebased(0.5, setup: voice, at: t0 + .seconds(10))
        #expect(!model.visible)
        #expect(model.level == 0.5)
        // iOS reports that volume once more, late
        model.reported(0.4375, setup: voice, lastChange: t0 + .seconds(10), at: t0 + .milliseconds(11_500))
        #expect(!model.visible)
        // The first key
        model.reported(0.5, setup: voice, lastChange: t0 + .seconds(10), at: t0 + .seconds(20))
        #expect(model.visible)
        #expect(model.initialLevel == 0.4375)
        // A rebase with the same setup keeps the keys coming
        let same = VolumeDialModel()
        same.reported(0.75, setup: shell, lastChange: t0, at: t0)
        same.rebased(0.75, setup: shell, at: t0 + .seconds(10))
        same.reported(0.8125, setup: shell, lastChange: t0 + .seconds(10), at: t0 + .milliseconds(10_600))
        #expect(same.visible)
    }

    @Test func leavingTheStreamDoesNotShowTheDial() {
        let model = VolumeDialModel()
        let stream = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeMoviePlayback", options: 0,
                                        output: "Speaker")
        let shell = VolumeSessionSetup(category: "AVAudioSessionCategoryPlayback", mode: "AVAudioSessionModeDefault", options: 1,
                                       output: "Speaker")
        let t0 = ContinuousClock.now
        model.reported(0.5, setup: stream, lastChange: t0, at: t0)
        // The stream deactivates its session, the interface sounds set theirs
        model.reported(0.375, setup: stream, lastChange: t0 + .seconds(2), at: t0 + .seconds(2))
        model.reported(0.4375, setup: shell, lastChange: t0 + .seconds(2), at: t0 + .milliseconds(2600))
        #expect(!model.visible)
        model.reported(0.5, setup: shell, lastChange: t0 + .seconds(2), at: t0 + .seconds(4))
        #expect(model.visible)
    }

    @Test func onlyIPhoneAndIPadShowTheDial() {
        #if os(iOS)
        #expect(VolumeDialModel.isSupported)
        #else
        #expect(!VolumeDialModel.isSupported)
        #endif
    }
}

/// The volume hider lies in every active window, so iOS's own volume display never shows next to the dial.
struct VolumeHiderPlanTests {
    @Test func theActiveWindowGetsAHiderOnce() {
        // The shell's window is key: it gets one
        #expect(VolumeHiderPlan.attach(keyWindows: ["shell"], hosting: []) == ["shell"])
        #expect(VolumeHiderPlan.attach(keyWindows: ["shell"], hosting: ["shell"]).isEmpty)
        // Another window becomes key (a stream, an external display's scene): it gets one as well, the shell keeps its own
        #expect(VolumeHiderPlan.attach(keyWindows: ["stream", "external"], hosting: ["shell"]) == ["stream", "external"])
    }
}
