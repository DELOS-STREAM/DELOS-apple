import Testing
@testable import DelosInput

/// DELOS for Android's RazerHapticsStreamTest.kt, ported 1:1: the device rules of the Razer Kishi's haptics stream.
struct RazerHapticsStreamTests {
    private final class FakeTransport: RazerHapticsTransport, @unchecked Sendable {
        var sent: [[UInt8]] = []
        var ticking = false
        /// False while the writes fail (the iPad's driver refuses a frame while the last one is still pending).
        var accepting = true
        var silentCalls = 0
        var answered: [Int] = []
        var deadCalls = 0
        func send(_ report: [UInt8]) -> Bool { sent.append(report); return accepting }
        func startTicks() { ticking = true }
        func stopTicks() { ticking = false }
        func silent() { silentCalls += 1 }
        func answering(after unanswered: Int) { answered.append(unanswered) }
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

    @Test func aPadThatStopsAnsweringIsReportedOnceAndKeepsGettingFrames() {
        stream.setLevels(left: 200, right: 200)
        for _ in 0..<20 { stream.tick() }
        #expect(transport.sent.count == 21)
        #expect(transport.sent.last == RazerHaptics.report(left: 200, right: 200))
        #expect(transport.ticking)
        #expect(transport.silentCalls == 1)
        #expect(transport.deadCalls == 0)
    }

    /// A Kishi V3 Pro XL stopped answering everything after a few changes of its own vibration strength and woke when a stick
    /// moved (iPad, 2026-12-13); the stream had given up after ten frames, so the pad stayed still until it was replugged.
    @Test func aPadThatPausesRumblesAgainWithItsNextEcho() {
        stream.setLevels(left: 200, right: 200)
        for _ in 0..<5 { tickAndEcho() }
        // A second of rumble without an answer, the writes failing
        transport.accepting = false
        for _ in 0..<33 { stream.tick() }
        transport.accepting = true
        stream.setLevels(left: 90, right: 40)
        tickAndEcho()
        #expect(transport.answered == [34])
        #expect(transport.sent.last == RazerHaptics.report(left: 90, right: 40))
        for _ in 0..<50 { tickAndEcho() }
        #expect(transport.ticking)
        #expect(transport.silentCalls == 1)
        #expect(transport.deadCalls == 0)
        // The next pause is reported again
        for _ in 0...RazerHaptics.silentAfterUnanswered { stream.tick() }
        #expect(transport.silentCalls == 2)
    }

    @Test func aPadSilentThroughTenSecondsOfRumbleIsReportedForRepluggingOncePerSilence() {
        stream.setLevels(left: 200, right: 200)
        for _ in 0..<RazerHaptics.deadAfterUnanswered + 100 { stream.tick() }
        #expect(transport.deadCalls == 1)
        #expect(transport.ticking)
        // A rumble that stops and starts again in the same silence is not reported again
        stream.setLevels(left: 0, right: 0)
        stream.setLevels(left: 200, right: 200)
        #expect(transport.deadCalls == 1)
        // Once the pad has answered, a new long silence is
        stream.echo()
        for _ in 0...RazerHaptics.deadAfterUnanswered { stream.tick() }
        #expect(transport.deadCalls == 2)
    }

    @Test func answeredFramesKeepStreaming() {
        stream.setLevels(left: 200, right: 200)
        for _ in 0..<50 { tickAndEcho() }
        #expect(transport.ticking)
        #expect(transport.silentCalls == 0)
        #expect(transport.answered.isEmpty)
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

    /// A click of two frames.
    private let click = RazerHaptics.clickFrames(.firm, sensa: true)

    @Test func aClickWhileIdlePlaysItsFramesBackToBackAndTheSilentFrame() {
        #expect(click.count == 2)
        stream.playOnce(click)
        #expect(transport.sent == [click[0]])
        #expect(transport.ticking)
        tickAndEcho()
        #expect(transport.sent == click)
        tickAndEcho()
        #expect(transport.sent == click + [RazerHaptics.silentReport()])
        #expect(!transport.ticking)
        tickAndEcho()
        #expect(transport.sent.count == 3)
    }

    @Test func aClickDuringRumbleTakesItsFramesAndTheRumbleGoesOn() {
        stream.setLevels(left: 128, right: 128)
        stream.playOnce(click)
        tickAndEcho()
        tickAndEcho()
        tickAndEcho()
        let rumble = RazerHaptics.report(left: 128, right: 128)
        #expect(transport.sent == [rumble] + click + [rumble])
        #expect(transport.ticking)
    }

    @Test func aRumbleStoppingBeforeAWaitingClickStillPlaysIt() {
        stream.setLevels(left: 128, right: 128)
        stream.playOnce(click)
        stream.setLevels(left: 0, right: 0)
        tickAndEcho()
        tickAndEcho()
        tickAndEcho()
        #expect(transport.sent == [RazerHaptics.report(left: 128, right: 128)] + click + [RazerHaptics.silentReport()])
        #expect(!transport.ticking)
    }

    @Test func aNewerClickReplacesTheFramesStillWaiting() {
        let tick = RazerHaptics.clickFrames(.tick, sensa: true)
        stream.playOnce(click)
        stream.playOnce(tick)
        tickAndEcho()
        tickAndEcho()
        #expect(transport.sent == [click[0]] + tick + [RazerHaptics.silentReport()])
    }

    @Test func aClosedStreamPlaysNoClick() {
        stream.close()
        stream.playOnce(click)
        #expect(transport.sent.isEmpty)
    }
}
