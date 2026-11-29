import Testing
@testable import DelosUI

/// CueHapticsTest.kt of DELOS for Android: where an interface cue's haptics go.
@MainActor
@Suite struct CueHapticsTests {
    private final class Pad: Rumbler {
        var buzzes: [Buzz] = []
        func play(_ buzz: Buzz) { buzzes.append(buzz) }
    }

    @MainActor private final class Routing {
        var deviceCues: [Cue] = []
        let padA = Pad(), padB = Pad()
        lazy var pads: [any Rumbler] = [padA, padB]
        lazy var haptics = CueHaptics(device: { [unowned self] in deviceCues.append($0) }, controllers: { [unowned self] in pads })
    }

    @Test func withControllersACueBuzzesEveryControllerAndNotTheDevice() {
        let routing = Routing()
        routing.haptics.play(.select)
        #expect(routing.deviceCues.isEmpty)
        #expect(routing.padA.buzzes.count == 1 && routing.padB.buzzes.count == 1)
        #expect(routing.padA.buzzes[0].timings == [0, 70])
        #expect(routing.padB.buzzes[0].amplitudes == [0, CueHaptics.full])
    }

    @Test func noControllerBuzzesTheDevice() {
        let routing = Routing()
        routing.pads = []
        routing.haptics.play(.move)
        #expect(routing.deviceCues == [.move])
    }

    @Test func hapticsOffBuzzNothing() {
        let routing = Routing()
        routing.haptics.enabled = false
        Cue.allCases.forEach { routing.haptics.play($0) }
        routing.pads = []
        Cue.allCases.forEach { routing.haptics.play($0) }
        #expect(routing.deviceCues.isEmpty && routing.padA.buzzes.isEmpty)
    }

    @Test func announcementsBuzzNothingAnywhere() {
        #expect(CueHaptics.noHaptics == [.undo, .toastInfo, .toastWarning, .toastSuccess, .padConnect, .padDisconnect, .streamEnd])
        let routing = Routing()
        CueHaptics.noHaptics.forEach { routing.haptics.play($0) }
        routing.pads = []
        CueHaptics.noHaptics.forEach { routing.haptics.play($0) }
        #expect(routing.deviceCues.isEmpty && routing.padA.buzzes.isEmpty && routing.padB.buzzes.isEmpty)
    }

    @Test func everyCueThatBuzzesHasAControllerPulse() {
        for cue in Cue.allCases where !CueHaptics.noHaptics.contains(cue) {
            let buzz = CueHaptics.buzz(for: cue)
            #expect(buzz != nil, "\(cue)")
            #expect(buzz?.timings.count == buzz?.amplitudes.count)
        }
        #expect(CueHaptics.buzz(for: .move)?.timings == [0, 50])
        #expect(CueHaptics.buzz(for: .streamStart)?.timings == [0, 70])
    }

    @Test func anErrorIsADoublePulse() {
        #expect(CueHaptics.buzz(for: .error)?.timings == [0, 60, 80, 60])
    }

    @Test func feedbackRoutesThroughTheSwitchAndTheCallersChoice() {
        let pad = Pad()
        let feedback = Feedback(sounds: NoSounds(), controllers: { [pad] })
        feedback.play(.select)
        feedback.play(.open, haptics: false)
        #expect(pad.buzzes.count == 1)
        feedback.hapticsEnabled = false
        feedback.play(.select)
        #expect(pad.buzzes.count == 1)
    }

    private final class NoSounds: CueSoundPlaying, Sendable {
        func play(_ cue: Cue) {}
    }
}
