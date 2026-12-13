import Testing
@testable import DelosInput

/// DELOS for Android's RazerHapticsStreamTest.kt, ported 1:1: the device rules of the Razer Kishi's haptics stream.
struct RazerHapticsStreamTests {
    private final class FakeTransport: RazerHapticsTransport, @unchecked Sendable {
        var sent: [[UInt8]] = []
        var ticking = false
        var deadCalls = 0
        func send(_ report: [UInt8]) -> Bool { sent.append(report); return true }
        func startTicks() { ticking = true }
        func stopTicks() { ticking = false }
        func dead() { deadCalls += 1 }
    }

    private let transport = FakeTransport()
    private let stream: RazerHapticsStream

    init() { stream = RazerHapticsStream(transport: transport) }

    /// One 30 ms tick as the platform clock delivers it, and the pad's answer.
    private func tickAndEcho() {
        if transport.ticking { stream.tick() }
        stream.echo()
    }

    @Test func nothingIsSentWhileIdle() {
        stream.setLevels(left: 0, right: 0)
        stream.tick()
        stream.setLevels(left: 3, right: 2) // below one 6-bit step: silence
        #expect(transport.sent.isEmpty)
        #expect(!transport.ticking)
    }

    @Test func rumbleStreamsFramesAndStopsWithOneSilentFrame() {
        stream.setLevels(left: 128, right: 128)
        #expect(transport.ticking)
        for _ in 0..<3 { tickAndEcho() }
        stream.setLevels(left: 0, right: 0)
        #expect(!transport.ticking)
        #expect(transport.sent.count == 5)
        for report in transport.sent.prefix(4) { #expect(report == RazerHaptics.report(left: 128, right: 128)) }
        #expect(transport.sent.last == RazerHaptics.silentReport())
        // Idle again: a late tick and another zero send nothing
        stream.tick()
        stream.setLevels(left: 0, right: 0)
        #expect(transport.sent.count == 5)
    }

    @Test func changedLevelsGoOutWithTheNextTick() {
        stream.setLevels(left: 255, right: 0)
        stream.echo()
        stream.setLevels(left: 64, right: 200)
        #expect(transport.sent.count == 1)
        tickAndEcho()
        #expect(transport.sent.last == RazerHaptics.report(left: 64, right: 200))
    }

    @Test func everyWriteIsAValidFrame() {
        stream.setLevels(left: 300, right: -5)
        tickAndEcho()
        stream.setLevels(left: 0, right: 0)
        for report in transport.sent {
            #expect(report[0] == 0x02)
            #expect(report[4] == 0x0e)
        }
        #expect(transport.sent.first == RazerHaptics.report(left: 255, right: 0))
    }

    @Test func tenUnansweredFramesStopTheStreamForGood() {
        stream.setLevels(left: 200, right: 200)
        for _ in 0..<20 where transport.ticking { stream.tick() }
        #expect(transport.sent.count == RazerHaptics.deadAfterUnanswered)
        #expect(!transport.ticking)
        #expect(transport.deadCalls == 1)
        #expect(stream.isDead)
        // Dead until the pad is replugged (a new stream): nothing more is written, not even on a new rumble
        stream.echo()
        stream.setLevels(left: 255, right: 255)
        #expect(transport.sent.count == RazerHaptics.deadAfterUnanswered)
    }

    @Test func answeredFramesKeepStreaming() {
        stream.setLevels(left: 200, right: 200)
        for _ in 0..<50 { tickAndEcho() }
        #expect(transport.ticking)
        #expect(transport.deadCalls == 0)
    }

    @Test func closeWhileRumblingSendsTheSilentFrameAndNothingAfter() {
        stream.setLevels(left: 100, right: 100)
        stream.close()
        #expect(!transport.ticking)
        #expect(transport.sent.last == RazerHaptics.silentReport())
        let count = transport.sent.count
        stream.setLevels(left: 255, right: 255)
        stream.tick()
        stream.close()
        #expect(transport.sent.count == count)
    }

    @Test func closeWhileIdleSendsNothing() {
        stream.close()
        #expect(transport.sent.isEmpty)
    }
}
