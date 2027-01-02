@testable import DelosMedia
import Foundation
import Testing

/// A device whose clock runs faster than the PC's: the sound would run dry a little for ever (AudioCatchUp.refill).
struct AudioRefillTests {
    private static let rate = 48_000, packet = 240

    /// Plays `seconds` of a 330 Hz tone sent at `rate` by an output that asks for `drift` more, packets up to `jitterMs` late.
    private func play(drift: Double, refill: Bool, jitterMs: Double = 1, seconds: Int = 40) -> (silentMs: Double, biggestStep: Float, queuedMs: Double) {
        let ring = AudioRing(channels: 1, capacityFrames: Self.rate / 4, maxFrames: 60 * 48)
        var catchUp = AudioCatchUp(keepMs: 10, rate: Self.rate, channels: 1), random = SystemRandomNumberGenerator()
        var buffer = [Float](repeating: 0, count: Self.packet * 2), block = [Float](repeating: 0, count: Self.packet)
        var sent = 0, step: Float = 0, last: Float = 0, settled = false
        let blockMs = 5 / (1 + drift)
        var arrival = 0.0, now = 0.0
        while now < Double(seconds) * 1000 {
            while arrival <= now {
                for i in 0..<Self.packet { buffer[i] = 0.5 * sin(2 * .pi * 330 * Float((sent + i) % (Self.rate)) / Float(Self.rate)) }
                sent += Self.packet
                let low = ring.takeLowestFrames().map { Float($0) / 48 }
                buffer.withUnsafeMutableBufferPointer {
                    var frames = catchUp.play(UnsafeMutableBufferPointer(rebasing: $0.prefix(Self.packet)), backlogMs: low, ranDry: low == 0, nowMs: Int(now))
                    if refill { frames = catchUp.refill($0, frames: frames, backlogMs: low, nowMs: Int(now)) }
                    ring.write(UnsafeBufferPointer(rebasing: $0.prefix(frames)))
                }
                arrival = Double(sent / Self.packet) * 5 + Double.random(in: 0...jitterMs, using: &random)
            }
            block.withUnsafeMutableBufferPointer { _ = ring.read(into: $0) }
            if now > 5_000 {
                if !settled { settled = true; _ = ring.takeSilentFrames() } else { for v in block { step = max(step, abs(v - last)); last = v } }
            }
            last = block[Self.packet - 1]
            now += blockMs
        }
        return (Double(ring.takeSilentFrames()) / 48, step, Double(ring.queuedFrames) / 48)
    }

    @Test(arguments: [0.002, 0.0005]) func aFasterClockIsNotHeard(_ drift: Double) {
        let before = play(drift: drift, refill: false), now = play(drift: drift, refill: true)
        #expect(before.silentMs > 10 * drift / 0.0005)
        #expect(now.silentMs < before.silentMs / 20, "\(now.silentMs) ms of silence")
        // The tone itself moves by 0.022 from one sample to the next; a click would be many times that
        #expect(now.biggestStep < 0.06, "a step of \(now.biggestStep)")
        #expect(now.queuedMs < 15)
    }

    @Test func anEvenClockIsLeftAlone() {
        let even = play(drift: 0, refill: true, jitterMs: 3)
        #expect(even.silentMs < 1 && even.queuedMs < 15)
    }

    @Test func theLongerPacketRepeatsItsStart() {
        var buffer = (0..<480).map { Float($0) }
        let frames = buffer.withUnsafeMutableBufferPointer { AudioCut(frames: 100, fade: 20, likeness: 1).add(to: $0, frames: 240, channels: 1) }
        #expect(frames == 340)
        #expect(Array(buffer[0..<100]) == (0..<100).map { Float($0) })
        #expect(Array(buffer[120..<340]) == (20..<240).map { Float($0) })
        #expect(buffer[100] > 95 && buffer[119] < 25)
    }
}
