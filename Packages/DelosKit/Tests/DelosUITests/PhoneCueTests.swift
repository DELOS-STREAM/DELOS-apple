import Foundation
import Synchronization
import Testing
@testable import DelosUI

/// What the iPhone's haptic player does with the cues it gets.
@MainActor
@Suite struct PhoneCueTests {
    private struct Failure: Error {}

    private final class Engine: CueEngine, @unchecked Sendable {
        var onStop: (@Sendable (Bool) -> Void)?
        var starts = 0, stops = 0
        var patterns: [CuePlay: [CueTap]] = [:]
        var played: [CuePlay] = [], delays: [Double] = [], cuts: [CuePlay] = []
        var fails = false
        func start() throws { starts += 1 }
        func stop() { stops += 1 }
        func load(_ patterns: [CuePlay: [CueTap]]) throws { self.patterns = patterns }
        func play(_ play: CuePlay, after delay: Double) throws {
            if fails { throw Failure() }
            played.append(play)
            delays.append(delay)
        }
        func cut(_ play: CuePlay) throws { cuts.append(play) }
    }

    /// A player on a clock of its own; [engines]: all it made.
    private final class Rig: Sendable {
        let now = Mutex(100.0)
        let made = Mutex<[Engine]>([])
        let broken = Mutex(false)
        var engines: [Engine] { made.withLock { $0 } }
        var engine: Engine { engines.last! }

        func player(_ tuning: CueTuning = CueTuning()) -> PhoneCuePlayer {
            PhoneCuePlayer(tuning: tuning, clock: { self.now.withLock { $0 } }) {
                if self.broken.withLock({ $0 }) { throw Failure() }
                let engine = Engine()
                self.made.withLock { $0.append(engine) }
                return engine
            }
        }

        func wait(_ seconds: Double) { now.withLock { $0 += seconds } }
    }

    private final class Sounds: CueSoundPlaying, Sendable {
        let cues = Mutex<[Cue]>([])
        let latency: Double
        init(latency: Double = 0) { self.latency = latency }
        func play(_ cue: Cue) { cues.withLock { $0.append(cue) } }
        var played: [Cue] { cues.withLock { $0 } }
    }

    private final class Pad: Rumbler {
        var played: [CueHaptic] = []
        func play(_ haptic: CueHaptic) { played.append(haptic) }
    }

    private final class Connected { var pads: [any Rumbler] = [] }

    @Test func theEngineAndItsPatternsAreReadyBeforeTheFirstCue() {
        let rig = Rig(), player = rig.player()
        player.prepare()
        player.settle()
        #expect(rig.engine.starts == 1 && rig.engine.played.isEmpty)
        #expect(rig.engine.patterns[CuePlay(cue: .open)]?.count == 4)
        player.play(.open)
        player.settle()
        #expect(rig.engines.count == 1 && rig.engine.starts == 1 && rig.engine.played == [CuePlay(cue: .open)])
    }

    @Test func aHeldDirectionPlaysTheWeakerStep() {
        let rig = Rig(), player = rig.player()
        player.play(.move)
        player.settle()
        rig.wait(0.5)
        player.play(.move, repeating: true)
        player.settle()
        #expect(rig.engine.played == [CuePlay(cue: .move), CuePlay(cue: .move, held: true)])
        // A single press after it is a full one again
        rig.wait(0.5)
        player.play(.move)
        player.settle()
        #expect(rig.engine.played.last == CuePlay(cue: .move))
    }

    @Test func aQuickRunOfStepsIsHeldTooAndOtherCuesNever() {
        var voice = CueVoice()
        #expect(voice.next(.step, at: 0, repeating: false, lasts: 0)?.play.held == false)
        #expect(voice.next(.step, at: 0.06, repeating: false, lasts: 0)?.play.held == true)
        #expect(voice.next(.step, at: 0.4, repeating: false, lasts: 0)?.play.held == false)
        #expect(voice.next(.select, at: 1, repeating: true, lasts: 0.05)?.play.held == false)
    }

    @Test func aNewCueReplacesTheTailOfTheLast() {
        let rig = Rig(), player = rig.player()
        player.play(.streamStart)
        player.settle()
        rig.wait(0.1)
        player.play(.back)
        player.settle()
        #expect(rig.engine.cuts == [CuePlay(cue: .streamStart)])
        // Nothing is left of Back by now
        rig.wait(1)
        player.play(.select)
        player.settle()
        #expect(rig.engine.cuts.count == 1 && rig.engine.played.count == 3)
    }

    @Test func theFocusAPressMovesDoesNotCoverThePress() {
        var voice = CueVoice()
        #expect(voice.next(.menuClose, at: 0, repeating: false, lasts: 0.05) != nil)
        #expect(voice.next(.move, at: 0.02, repeating: false, lasts: 0) == nil)
        #expect(voice.next(.move, at: 0.2, repeating: false, lasts: 0) != nil)
        // A second report of one press is no second cue
        #expect(voice.next(.move, at: 0.21, repeating: false, lasts: 0) == nil)
    }

    @Test func hapticsWaitForTheSoundOnlyWhenItIsNear() {
        #expect(Feedback.hapticDelay(soundLatency: 0.03) == 0.03)
        #expect(Feedback.hapticDelay(soundLatency: 0.18) == 0)
        let rig = Rig(), player = rig.player()
        let feedback = Feedback(sounds: Sounds(latency: 0.03), phone: player)
        feedback.play(.select)
        feedback.soundsEnabled = false
        feedback.play(.open)
        player.settle()
        #expect(rig.engine.played == [CuePlay(cue: .select), CuePlay(cue: .open)])
        #expect(abs(rig.engine.delays[0] - 0.03) < 0.001 && rig.engine.delays[1] == 0)
    }

    @Test func switchedOffPlaysNothingAndAControllerTakesTheCues() {
        let rig = Rig(), player = rig.player(), pad = Pad()
        let connected = Connected()
        let feedback = Feedback(sounds: Sounds(), phone: player, controllers: { connected.pads })
        feedback.hapticsEnabled = false
        feedback.play(.select)
        player.settle()
        #expect(rig.engines.isEmpty && feedback.hapticsOutput == .off)
        feedback.hapticsEnabled = true
        connected.pads = [pad]
        feedback.play(.select)
        player.settle()
        #expect(rig.engine.played.isEmpty && pad.played == [.click] && feedback.hapticsOutput == .controller)
        connected.pads = []
        feedback.play(.toastInfo)
        feedback.play(.select)
        player.settle()
        #expect(rig.engine.played == [CuePlay(cue: .select)] && feedback.hapticsOutput == .phone)
    }

    @Test func withoutAnEngineTheSoundsPlayOn() {
        let rig = Rig(), player = rig.player(), sounds = Sounds()
        rig.broken.withLock { $0 = true }
        let feedback = Feedback(sounds: sounds, phone: player)
        feedback.play(.select)
        player.settle()
        #expect(sounds.played == [.select] && rig.engines.isEmpty)
        // It is tried again with the next cue
        rig.broken.withLock { $0 = false }
        rig.wait(1)
        feedback.play(.open)
        player.settle()
        #expect(rig.engine.played == [CuePlay(cue: .open)])
        #expect(Feedback(sounds: sounds).hapticsOutput == .none)
    }

    @Test func aResetEngineIsMadeAgainAndAStoppedOneStartedAgain() {
        let rig = Rig(), player = rig.player()
        player.prepare()
        player.settle()
        rig.engine.onStop?(false)
        player.settle()
        #expect(rig.engines.count == 1)
        player.play(.select)
        player.settle()
        #expect(rig.engines.count == 1 && rig.engine.starts == 2 && rig.engine.played.count == 1)
        rig.engine.onStop?(true)
        player.settle()
        // Ready before the next cue
        #expect(rig.engines.count == 2 && rig.engine.starts == 1 && !rig.engine.patterns.isEmpty)
        // The old engine's late word does not touch the new one
        rig.engines[0].onStop?(true)
        player.settle()
        #expect(rig.engines.count == 2)
    }

    @Test func aFailedCueMakesANewEngine() {
        let rig = Rig(), player = rig.player()
        player.prepare()
        player.settle()
        rig.engine.fails = true
        player.play(.select)
        player.settle()
        rig.wait(1)
        player.play(.select)
        player.settle()
        #expect(rig.engines.count == 2 && rig.engine.played.count == 1)
    }

    @Test func anUnusedEngineRestsAndWakesForTheNextCue() {
        let rig = Rig(), player = rig.player()
        player.play(.select)
        player.settle()
        rig.wait(PhoneCuePlayer.rest - 1)
        player.checkRest()
        #expect(rig.engine.stops == 0)
        rig.wait(2)
        player.checkRest()
        #expect(rig.engine.stops == 1)
        player.play(.select)
        player.settle()
        #expect(rig.engines.count == 1 && rig.engine.starts == 2 && rig.engine.played.count == 2)
    }

    // MARK: The trial page

    private func trial(_ feedback: Feedback) throws -> (HapticsTrial, CueTuningStore) {
        let store = CueTuningStore(defaults: try #require(UserDefaults(suiteName: "PhoneCueTests.\(UUID().uuidString)")))
        return (HapticsTrial(feedback: feedback, store: store), store)
    }

    @Test func theTrialsChoiceCountsForTheWholeAppAtOnce() throws {
        let rig = Rig(), player = rig.player(), sounds = Sounds()
        let feedback = Feedback(sounds: sounds, phone: player)
        let (trial, store) = try trial(feedback)
        player.prepare()
        #expect(trial.slide(HapticsTrial.strengthID, to: 52))
        #expect(!trial.slide(HapticsTrial.strengthID, to: 50))
        trial.activate(HapticsTrial.variantID(.open, .swell))
        player.settle()
        #expect(rig.engine.patterns[CuePlay(cue: .open)]?.count == 5)
        #expect(rig.engine.patterns[CuePlay(cue: .error)]?.first?.intensity == 0.325)
        #expect(rig.engine.played == [CuePlay(cue: .open)] && sounds.played == [.open])
        #expect(store.load() == feedback.tuning && store.load().strength == 50)
        #expect(feedback.tuning.logLine.contains("strength=50%") && feedback.tuning.logLine.contains(" open=swell "))
        trial.step(HapticsTrial.soundID, by: 1)
        feedback.play(.back)
        #expect(sounds.played == [.open])
        trial.activate(HapticsTrial.resetID)
        #expect(feedback.tuning == CueTuning() && store.load() == CueTuning())
    }

    @Test func everyCueIsARowAndThePressedOneOffersItsVariants() throws {
        let rig = Rig(), player = rig.player(), sounds = Sounds()
        let feedback = Feedback(sounds: sounds, phone: player)
        feedback.soundsEnabled = false
        feedback.hapticsEnabled = false
        let (trial, _) = try trial(feedback)
        let closed = trial.rows().map(\.id)
        #expect(Cue.allCases.allSatisfy { closed.contains(HapticsTrial.cueID($0)) })
        #expect(!closed.contains { $0.hasPrefix("haptics_variant_") })
        // The page plays both whatever the settings say, and the press itself adds no cue
        feedback.activate(.select) { trial.activate(HapticsTrial.cueID(.select)); return true }
        player.settle()
        #expect(sounds.played == [.select] && rig.engine.played == [CuePlay(cue: .select)])
        let open = trial.rows().map(\.id)
        let at = try #require(open.firstIndex(of: HapticsTrial.cueID(.select)))
        #expect(Array(open[(at + 1)...].prefix(3)) == [CueVariant.taps, .swell, .single].map { HapticsTrial.variantID(.select, $0) })
        #expect(Set(open).count == open.count)
    }

    #if os(macOS)
    /// The real page under the real router: a held Down is felt as held, and a press plays its cue and opens its variants.
    @Test func thePageWorksWithAController() async throws {
        defer { UserDefaults().removePersistentDomain(forName: "ShellHarness.haptics") }
        let rig = Rig(), player = rig.player()
        let feedback = Feedback(sounds: Sounds(), phone: player)
        let shell = ShellHarness()
        shell.layers.feedback = feedback
        shell.router.feedback = feedback
        await shell.open(.hapticsTrial)
        #expect(await shell.waitFor(HapticsTrial.cueID(.select)))
        #expect(shell.focused == HapticsTrial.outputID)
        shell.letGatesPass()
        shell.press(.down)
        #expect(shell.focused == HapticsTrial.strengthID)
        rig.wait(1)
        shell.press(.down, repeatCount: 3)
        player.settle()
        #expect(rig.engine.played.last == CuePlay(cue: .move, held: true))
        shell.navigator.focus.focus(AnyHashable(HapticsTrial.cueID(.select)))
        rig.wait(1)
        shell.press(.accept)
        player.settle()
        #expect(rig.engine.played.last == CuePlay(cue: .select))
        #expect(await shell.waitFor(HapticsTrial.variantID(.select, .swell)))
    }
    #endif

    @Test func onlyAnIPhonesDebugBuildOffersTheTrial() {
        #expect(HapticsTrialSetting.rows(.about, offered: true).map(\.id) == [HapticsTrialSetting.id])
        #expect(HapticsTrialSetting.rows(.about, offered: false).isEmpty && HapticsTrialSetting.rows(.stream, offered: true).isEmpty)
        #expect(SettingScopes.known(HapticsTrialSetting.id) && SettingsSections.place(HapticsTrialSetting.id) != nil)
    }
}
