import AVFoundation
import Synchronization
import Testing
@testable import DelosUI

@MainActor
@Suite struct FeedbackTests {
    private final class Sounds: CueSoundPlaying, Sendable {
        let cues = Mutex<[Cue]>([])
        func play(_ cue: Cue) { cues.withLock { $0.append(cue) } }
        var played: [Cue] { cues.withLock { $0 } }
    }

    @Test func mediaMuteDoesNotSuppressActionAccountingAndCannotLeakSound() {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        feedback.soundsEnabled = false
        feedback.play(.select)
        #expect(sounds.played.isEmpty)
        feedback.soundsEnabled = true
        feedback.play(.open)
        #expect(sounds.played == [.open])
        #expect(feedback.playedCount == 2)
    }

    @Test func anActionsExplicitCueReplacesTheDefaultAcrossAudioBackends() {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        feedback.activate(.select) { feedback.play(.back); return true }
        #expect(sounds.played == [.back])
    }

    @Test func initialAndProgrammaticallyRestoredFocusAreSilent() {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        feedback.focusMoved()
        #expect(sounds.played.isEmpty)
        feedback.focusMoved()
        #expect(sounds.played == [.move])
        feedback.silenceNextFocus()
        feedback.focusMoved()
        #expect(sounds.played == [.move])
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64 = 17
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    @Test func randomTakesNeverRepeatAndReachEveryTake() {
        var selection = CueTakeSelection()
        var random = Random()
        for cue in Cue.allCases {
            var previous: Int?
            var seen: Set<Int> = []
            for _ in 0..<1000 {
                let take = selection.next(cue, using: &random)
                #expect(take != previous)
                #expect((0..<4).contains(take))
                seen.insert(take)
                previous = take
            }
            #expect(seen == Set(0..<4))
        }
    }

    @Test func repeatGuardDropsOnlySameCueInsideThreshold() {
        var guarder = CueRepeatGuard()
        let first = guarder.accepts(.move, at: 0)
        let duplicate = guarder.accepts(.move, at: 0.034)
        let other = guarder.accepts(.menuClose, at: 0.034)
        let boundary = guarder.accepts(.move, at: 0.035)
        #expect(first)
        #expect(!duplicate)
        #expect(other)
        #expect(boundary)
    }

    @Test func everyCueDecodesFourStereoTakes() throws {
        let buffers = try MediaCueSounds.loadBuffers()
        #expect(buffers.count == Cue.allCases.count)
        for cue in Cue.allCases {
            let takes = try #require(buffers[cue])
            #expect(takes.count == 4)
            for take in takes {
                #expect(take.frameLength > 0)
                #expect(take.format.sampleRate == 48_000)
                #expect(take.format.channelCount == 2)
            }
            print("Cue \(cue.rawValue): \(takes.count) loaded takes")
        }
    }

    @Test func announcementsAndUndoHaveNoHaptics() {
        for cue in [Cue.undo, .toastInfo, .toastWarning, .toastSuccess, .padConnect, .padDisconnect, .streamEnd] {
            #expect(cue.haptic == .none)
        }
        #expect(Cue.toggle.haptic == .confirm)
        #expect(Cue.step.haptic == .tick)
        #expect(Cue.menuClose.haptic == .tick)
    }

    @Test func toastKindsSoundOnlyInShell() {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        let toasts = Toasts()
        toasts.feedback = feedback
        for kind in [ToastKind.info, .warning, .success, .error] { toasts.show("Test", kind: kind) }
        #expect(sounds.played == [.toastInfo, .toastWarning, .toastSuccess, .error])
        toasts.soundsAllowed = { false }
        toasts.show("Stream", kind: .error)
        #expect(sounds.played.count == 4)
    }

    @Test func closingPopupAndReturningFocusBothReachMixer() {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        feedback.focusMoved()
        feedback.play(.menuClose)
        feedback.focusMoved()
        #expect(sounds.played == [.menuClose, .move])
    }

    @Test func popupCloseUsesItsOwnCueButSubmenuBackKeepsBack() {
        let sounds = Sounds()
        let feedback = Feedback(sounds: sounds)
        feedback.hapticsEnabled = false
        let layers = Layers()
        layers.feedback = feedback
        let menu = ContextMenu(title: "Menu", items: [
            MenuItem(icon: "", label: "More", children: [MenuItem(icon: "", label: "Item")])
        ])
        layers.openContextMenu(menu, anchor: nil)
        layers.choose(0)
        layers.back()
        layers.back()
        #expect(sounds.played == [.menuOpen, .back, .menuClose])
    }

    @Test func takeSelectionRemembersEachCueIndependently() {
        var selection = CueTakeSelection()
        var random = Random()
        var last: [Cue: Int] = [:]
        for _ in 0..<100 {
            for cue in Cue.allCases {
                let next = selection.next(cue, using: &random)
                #expect(last[cue] != next)
                last[cue] = next
            }
        }
    }
}
