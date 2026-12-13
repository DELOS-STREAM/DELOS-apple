import CoreHaptics
import DelosInput
import Testing
@testable import DelosUI

/// CueHapticsTest.kt of DELOS for Android: where an interface cue's haptics go, and the five feels every output plays.
@MainActor
@Suite struct CueHapticsTests {
    private final class Pad: Rumbler {
        var played: [CueHaptic] = []
        func play(_ haptic: CueHaptic) { played.append(haptic) }
    }

    @MainActor private final class Routing {
        var device: [CueHaptic] = []
        let padA = Pad(), padB = Pad()
        lazy var pads: [any Rumbler] = [padA, padB]
        lazy var haptics = CueHaptics(device: { [unowned self] in device.append($0) }, controllers: { [unowned self] in pads })
    }

    @Test func withControllersACuePlaysOnEveryControllerAndNotTheDevice() {
        let routing = Routing()
        routing.haptics.play(.select)
        #expect(routing.device.isEmpty)
        #expect(routing.padA.played == [.click] && routing.padB.played == [.click])
    }

    @Test func noControllerPlaysOnTheDevice() {
        let routing = Routing()
        routing.pads = []
        routing.haptics.play(.move)
        #expect(routing.device == [.tick])
    }

    @Test func hapticsOffPlayNothing() {
        let routing = Routing()
        routing.haptics.enabled = false
        Cue.allCases.forEach { routing.haptics.play($0) }
        routing.pads = []
        Cue.allCases.forEach { routing.haptics.play($0) }
        #expect(routing.device.isEmpty && routing.padA.played.isEmpty)
    }

    @Test func announcementsPlayNothingAnywhere() {
        #expect(CueHaptics.noHaptics == [.undo, .toastInfo, .toastWarning, .toastSuccess, .padConnect, .padDisconnect, .streamEnd])
        let routing = Routing()
        CueHaptics.noHaptics.forEach { routing.haptics.play($0) }
        routing.pads = []
        CueHaptics.noHaptics.forEach { routing.haptics.play($0) }
        #expect(routing.device.isEmpty && routing.padA.played.isEmpty && routing.padB.played.isEmpty)
    }

    @Test func eachKindOfCueHasItsFeel() {
        // owner, 2026-12-13: move ticks, select clicks, back is soft, an error is a double, a tab switch a swipe
        #expect(Cue.move.haptic == .tick)
        #expect(Cue.select.haptic == .click)
        #expect(Cue.back.haptic == .soft)
        #expect(Cue.error.haptic == .double)
        #expect(Cue.tab.haptic == .swipe)
        #expect(Cue.streamStart.haptic == .click)
    }

    @Test func everyFeelHasTapsAndAPattern() throws {
        for haptic in CueHaptic.allCases where haptic != .none {
            #expect(!CueTaps.taps(for: haptic).isEmpty, "\(haptic)")
            #expect(try CueTaps.pattern(for: haptic) != nil, "\(haptic)")
        }
        #expect(try CueTaps.pattern(for: .none) == nil)
    }

    @Test func theFeelsDifferInLengthSharpnessAndRhythm() {
        func taps(_ haptic: CueHaptic) -> [CueTap] { CueTaps.taps(for: haptic) }
        func length(_ haptic: CueHaptic) -> Double { taps(haptic).map { $0.time + $0.duration }.max()! }
        // A tick is one instant tap, a click a 70 ms thunk, a swipe longer, a soft swell the longest
        #expect(length(.tick) == 0 && length(.click) > 0 && length(.swipe) > length(.click) && length(.soft) > length(.swipe))
        // A tick is the sharpest tap, a soft click the weakest and dullest
        let tick = taps(.tick)[0]
        for haptic in CueHaptic.allCases where haptic != .none && haptic != .tick {
            #expect(taps(haptic).allSatisfy { $0.sharpness < tick.sharpness }, "\(haptic)")
            #expect(haptic == .soft || taps(haptic).map(\.intensity).max()! > taps(.soft)[0].intensity, "\(haptic)")
        }
        #expect(taps(.soft).allSatisfy { $0.sharpness <= taps(.click).map(\.sharpness).min()! })
        // A double: two buzzes the gap apart, each a tap over a continuous buzz
        #expect(Set(taps(.double).map(\.time)) == [0, 0.2])
        #expect(taps(.double).filter { $0.duration > 0 }.count == 2)
    }

    @Test func aFeelShapesOneContinuousTapAtMost() {
        // An envelope's curves act on everything playing while they run: two shaped taps would shape each other
        for haptic in CueHaptic.allCases {
            #expect(CueTaps.taps(for: haptic).filter { $0.envelope != .flat }.count <= 1, "\(haptic)")
        }
    }

    @Test func aKishiPlaysEachFeelAsItsClicks() {
        func clicks(_ haptic: CueHaptic) -> [RazerClick] { KishiCueRumbler.clicks(for: haptic, sensa: true) }
        func click(_ kind: RazerClickKind, at milliseconds: Int = 0) -> RazerClick {
            RazerClick(milliseconds: milliseconds, frames: RazerHaptics.clickFrames(kind, sensa: true))
        }
        #expect(clicks(.tick) == [click(.tick)])
        #expect(clicks(.click) == [click(.firm)])
        #expect(clicks(.soft) == [click(.soft)])
        #expect(clicks(.double) == [click(.buzz), click(.buzz, at: 200)])
        #expect(clicks(.swipe) == [click(.swipe)])
        #expect(clicks(.none).isEmpty)
    }

    @Test func feedbackRoutesThroughTheSwitchAndTheCallersChoice() {
        let pad = Pad()
        let feedback = Feedback(sounds: NoSounds(), controllers: { [pad] })
        feedback.play(.select)
        feedback.play(.open, haptics: false)
        #expect(pad.played.count == 1)
        feedback.hapticsEnabled = false
        feedback.play(.select)
        #expect(pad.played.count == 1)
    }

    private final class NoSounds: CueSoundPlaying, Sendable {
        func play(_ cue: Cue) {}
    }
}
