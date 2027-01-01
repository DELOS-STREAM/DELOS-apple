import AVFoundation
import Foundation
import Testing
@testable import DelosUI

/// The iPhone's interface haptics as data, against the sounds they follow.
@MainActor
@Suite struct CuePatternTests {
    /// The times (s) at which [buffer] starts to sound anew: its strength over 4 ms jumps, at least 22 ms after the last time.
    private static func onsets(_ buffer: AVAudioPCMBuffer) -> [Double] {
        let samples = buffer.floatChannelData![0], window = Int(buffer.format.sampleRate * 0.004)
        let levels = stride(from: 0, to: Int(buffer.frameLength) - window, by: window).map { start in
            (start..<start + window).reduce(0) { $0 + Double(samples[$1] * samples[$1]) }.squareRoot()
        }
        let loudest = levels.max() ?? 0
        var found: [Double] = []
        for index in levels.indices {
            let before = index >= 2 ? levels[index - 2] : 0, time = Double(index) * 0.004
            guard levels[index] > loudest * 0.2, levels[index] > before * 1.6, found.last.map({ time - $0 > 0.022 }) ?? true else { continue }
            found.append(time)
        }
        return found
    }

    @Test func everyBeatOfASoundHasItsTap() throws {
        let sounds = try MediaCueSounds.loadBuffers()
        for cue in Cue.allCases {
            let onsets = Self.onsets(try #require(sounds[cue]?.first))
            let taps = try #require(CuePatterns.choices(cue).first { $0.variant == .taps }).taps
            #expect(taps.count == onsets.count, "\(cue): \(onsets)")
            for (tap, onset) in zip(taps, onsets) { #expect(abs(tap.time - onset) <= 0.010, "\(cue): \(tap.time) for \(onset)") }
        }
    }

    @Test func everyCueIsGentle() {
        for cue in Cue.allCases {
            for choice in CuePatterns.choices(cue) {
                #expect(choice.taps.allSatisfy { $0.intensity <= 0.65 }, "\(cue) \(choice.variant)")
            }
        }
    }

    @Test func everyPatternIsPlayableAtEveryTuning() throws {
        for (strength, sharpness) in [(5, 0), (100, 100), (150, 200)] {
            var tuning = CueTuning()
            tuning.strength = strength
            tuning.sharpness = sharpness
            for cue in Cue.allCases {
                for variant in CuePatterns.choices(cue).map(\.variant) where variant != .off {
                    tuning.choose(variant, for: cue)
                    let taps = tuning.taps(cue)
                    #expect(!taps.isEmpty)
                    _ = try CueTaps.pattern(taps)
                    #expect(taps.allSatisfy { (0...1).contains(CueTaps.intensity(of: $0, in: taps)) && (0...1).contains($0.sharpness) })
                }
            }
        }
    }

    /// A curve scales whatever plays and keeps its last value: a body that began late or ended early would bend taps it is not under.
    @Test func aSwellCarriesAllItsTaps() {
        for cue in Cue.allCases {
            for choice in CuePatterns.choices(cue) {
                let bodies = choice.taps.filter { $0.duration > 0 }
                #expect(bodies.count <= 1, "\(cue) \(choice.variant)")
                guard let body = bodies.first else { continue }
                #expect(body.time == 0 && choice.taps.allSatisfy { $0.time <= body.duration }, "\(cue) \(choice.variant)")
            }
        }
    }

    @Test func aTapOverASwellKeepsItsStrength() {
        let body = CueTap(time: 0, intensity: 0.3, sharpness: 0.2, duration: 0.1, envelope: .fall)
        let tap = CueTap(time: 0.05, intensity: 0.35, sharpness: 0.2)
        let asked = CueTaps.intensity(of: tap, in: [tap, body])
        #expect(asked > tap.intensity)
        #expect(abs(asked * CueTap.Envelope.fall.level(at: 0.5) - tap.intensity) < 0.001)
        #expect(CueTaps.intensity(of: body, in: [tap, body]) == body.intensity)
        #expect(CueTaps.intensity(of: tap, in: [tap]) == tap.intensity)
    }

    @Test func whatTheAppAnnouncesByItselfStaysStillUntilItIsChosen() {
        var tuning = CueTuning()
        #expect(Set(Cue.allCases.filter { tuning.taps($0).isEmpty }) == CueHaptics.noHaptics)
        tuning.choose(.taps, for: .toastSuccess)
        #expect(!tuning.taps(.toastSuccess).isEmpty)
    }

    @Test func aHeldStepIsClearlyWeakerAtEveryStrength() {
        for strength in [50, 100, 150] {
            var tuning = CueTuning()
            tuning.strength = strength
            for cue in [Cue.move, .step] {
                let single = tuning.taps(cue)[0].intensity, held = tuning.taps(cue, held: true)[0].intensity
                #expect(held < single * 0.7 && held > 0)
            }
        }
    }

    @Test func noStrengthPlaysNothing() {
        var tuning = CueTuning()
        tuning.strength = 0
        #expect(Cue.allCases.allSatisfy { tuning.taps($0).isEmpty })
    }

    @Test func aChoiceSurvivesTheAppAndAnUnreadableOneIsTheDesign() throws {
        let name = "CuePatternTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = CueTuningStore(defaults: defaults)
        #expect(store.load() == CueTuning())
        var tuning = CueTuning()
        tuning.strength = 70
        tuning.sound = false
        tuning.choose(.swell, for: .open)
        store.save(tuning)
        #expect(store.load() == tuning)
        #expect(store.load().variant(.open) == .swell)
        // A variant the cue does not have changes nothing
        tuning.choose(.round, for: .open)
        #expect(tuning.variant(.open) == .swell)
        defaults.set(Data("no".utf8), forKey: CueTuningStore.key)
        #expect(store.load() == CueTuning())
    }
}
