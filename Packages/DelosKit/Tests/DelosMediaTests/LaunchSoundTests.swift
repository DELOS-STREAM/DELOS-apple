import Testing
@testable import DelosMedia

/// The game's sound behind a start's launch scene (`LaunchSoundTest.kt`). One after another: the gain has one owner in the app.
@Suite(.serialized) struct LaunchSoundTests {
    private static let ms: UInt64 = 1_000_000

    /// Plays [seconds] of full samples in packets of 5 ms from [start] on, [each] called before every one; the samples of the first channel.
    private func play(_ fade: inout LaunchFade, from start: UInt64 = 0, packets: Int, channels: Int = 2, each: (Int) -> Void = { _ in }) -> [Float] {
        (0..<packets).flatMap { packet in
            each(packet)
            var samples = [Float](repeating: 1, count: 240 * channels)
            samples.withUnsafeMutableBufferPointer {
                fade.apply($0, channels: channels, rate: 48000, now: start + UInt64(packet) * 5 * Self.ms)
            }
            for frame in 0..<240 { #expect(Set(samples[frame * channels..<(frame + 1) * channels]).count == 1, "every channel alike") }
            return stride(from: 0, to: samples.count, by: channels).map { samples[$0] }
        }
    }

    @Test(arguments: [2, 6, 8]) func itIsSilentUntilThePictureIsSeenAndRisesToTheEndWithoutAStep(channels: Int) {
        let hold = LaunchSound.hold()
        var fade = LaunchFade()
        hold.connected(at: 0)
        // The exit's 1.7 s in 340 packets
        let heard = play(&fade, packets: 360, channels: channels) { hold.opening(Double($0) / 340, from: 0.36) }
        #expect(heard[..<(122 * 240)].allSatisfy { $0 == 0 })
        #expect(heard.last == 1)
        #expect(zip(heard, heard.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < 0.001 })
        // Half way it is half as loud: 10 dB below
        #expect(abs(LaunchSound.rise(opening: 0.68, from: 0.36) - 0.315) < 0.001)
        hold.full()
    }

    @Test func whatHasNoOpeningComesSoftly() {
        let hold = LaunchSound.hold()
        var fade = LaunchFade()
        #expect(play(&fade, packets: 4).allSatisfy { $0 == 0 })
        hold.full()
        let heard = play(&fade, packets: 12)
        #expect(heard.last == 1 && zip(heard, heard.dropFirst()).allSatisfy { $1 - $0 < 0.001 }, "50 ms, without a click")
        #expect(heard[239] < 0.11)
    }

    @Test func aStreamIsNeverSilentForGood() {
        let hold = LaunchSound.hold()
        #expect(hold.gain(at: 1000 * LaunchSound.longest) == 0, "a start may wait for its connection as long as it takes")
        hold.connected(at: 100)
        hold.connected(at: 5000)
        #expect(hold.gain(at: 99 + LaunchSound.longest) == 0 && hold.gain(at: 100 + LaunchSound.longest) == 1)
        // One that waited in the background has its whole time again
        hold.takenBack(at: LaunchSound.longest)
        #expect(hold.gain(at: 100 + LaunchSound.longest) == 0 && hold.gain(at: 2 * LaunchSound.longest) == 1)
        // A stream that ends behind its scene stays silent to its end
        let ended = LaunchSound.hold()
        ended.connected(at: 0)
        ended.ends(at: 10)
        #expect(ended.gain(at: 9 + LaunchSound.ends) == 0 && ended.gain(at: 10 + LaunchSound.ends) == 1)
        #expect(LaunchSound.rise(opening: .nan, from: 0.36) == 1 && LaunchSound.rise(opening: 1, from: 0.36) == 1)
        // The scene before has no say any more
        let next = LaunchSound.hold()
        hold.full()
        #expect(LaunchSound.gain(at: 0) == 0)
        next.full()
        #expect(LaunchSound.gain(at: 0) == 1)
    }
}
