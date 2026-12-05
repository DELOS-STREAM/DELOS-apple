import Testing
@testable import DelosPlayStation

/// The Network figure of a console stream: the round trip of reliable messages, timed to the ack's arrival at the socket.
struct RoundTripTests {
    private let ms: UInt64 = 1_000_000

    @Test func anAckWaitingInTheStreamQueueDoesNotCountAsNetwork() {
        var trip = PSRoundTrip()
        trip.sent(7, at: 1_000 * ms)
        // The ack reached the socket 9 ms later, then waited 203 ms behind video in the stream queue (iPad, 2026-12-05)
        let sample = trip.acked(7, arrivedNs: 1_009 * ms, processedNs: 1_212 * ms)
        #expect(sample == PSRoundTrip.Sample(networkMs: 9, queueMs: 203))
        #expect(trip.ms == 9)
        #expect(sample?.slow == true)
        #expect(sample?.source == "stream-queue")
    }

    @Test func aSlowNetworkIsNamedAsTheSource() {
        var trip = PSRoundTrip()
        trip.sent(1, at: 0)
        let sample = trip.acked(1, arrivedNs: 150 * ms, processedNs: 151 * ms)
        #expect(sample?.slow == true)
        #expect(sample?.source == "network")
        trip.sent(2, at: 200 * ms)
        #expect(trip.acked(2, arrivedNs: 260 * ms, processedNs: 290 * ms)?.slow == false)
    }

    @Test func aPartSentAgainGivesNoSample() {
        var trip = PSRoundTrip(initialMs: 5)
        trip.sent(3, at: 0)
        trip.resent(3)
        #expect(trip.acked(3, arrivedNs: 300 * ms, processedNs: 300 * ms) == nil)
        #expect(trip.ms == 5)
    }

    @Test func aCumulativeAckEndsEveryEarlierPart() {
        var trip = PSRoundTrip()
        trip.sent(UInt32.max, at: 0)
        trip.sent(0, at: 1 * ms)
        trip.sent(1, at: 2 * ms)
        // TSNs wrap: 1 acknowledges UInt32.max and 0 as well
        #expect(trip.acked(1, arrivedNs: 12 * ms, processedNs: 12 * ms)?.networkMs == 10)
        #expect(trip.acked(UInt32.max, arrivedNs: 20 * ms, processedNs: 20 * ms) == nil)
        #expect(trip.acked(0, arrivedNs: 20 * ms, processedNs: 20 * ms) == nil)
    }

    /// RFC 6298's weights, as PsStream.onRttSample: the first sample sets both, later ones move them by 1/8 and 1/4.
    @Test func smoothing() {
        var trip = PSRoundTrip()
        trip.sent(1, at: 0)
        _ = trip.acked(1, arrivedNs: 8 * ms, processedNs: 8 * ms)
        #expect(trip.ms == 8)
        #expect(trip.varianceMs == 4)
        trip.sent(2, at: 0)
        _ = trip.acked(2, arrivedNs: 16 * ms, processedNs: 16 * ms)
        #expect(trip.ms == 9)
        #expect(trip.varianceMs == 5)
    }

    /// Senkusha's measurement stands until the first ack, then the samples move it.
    @Test func startsFromTheMeasuredRoundTrip() {
        var trip = PSRoundTrip(initialMs: 4)
        #expect(trip.ms == 4)
        trip.sent(1, at: 0)
        _ = trip.acked(1, arrivedNs: 12 * ms, processedNs: 12 * ms)
        #expect(trip.ms == 5)
    }
}
