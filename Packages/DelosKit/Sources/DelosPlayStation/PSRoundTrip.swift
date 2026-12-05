/// The round trip of the stream's reliable messages (`PsStream.onControl` and `onRttSample` of DELOS for Android): the ack of a
/// message part sent once gives a sample, a part sent again gives none (its ack could answer either copy), and the samples
/// are smoothed with RFC 6298's weights.
///
/// A sample ends when the ack reached the socket. Android reads the clock on its receive thread straight after
/// `socket.receive`; here the reader hands each datagram to the stream queue, where an ack can wait behind the video in front of
/// it. That wait is the app's delay, not the network's, so it is reported apart from the round trip.
struct PSRoundTrip {
    /// One ack's timing: the round trip over the network and how long the ack then waited in the stream queue.
    struct Sample: Equatable {
        let networkMs: Double
        let queueMs: Double

        /// Over ``PSRoundTrip/slowMs`` in all, the delay the network figure once showed: worth a diagnostic line.
        var slow: Bool { networkMs + queueMs > PSRoundTrip.slowMs }

        /// The part that took longer: the network or the stream queue.
        var source: String { networkMs >= queueMs ? "network" : "stream-queue" }
    }

    /// A round trip above this is logged with its source.
    static let slowMs = 100.0

    /// The smoothed round trip; below 0 before the first sample.
    private(set) var ms: Double
    /// Its mean deviation.
    private(set) var varianceMs: Double = 0
    /// When each part not sent again went out (`DispatchTime` nanoseconds).
    private var sentAt: [UInt32: UInt64] = [:]

    /// Starts from [initialMs] (Senkusha's measurement), or below 0 to take the first sample as it is.
    init(initialMs: Double = -1) { ms = initialMs }

    mutating func sent(_ tsn: UInt32, at ns: UInt64) { sentAt[tsn] = ns }

    /// The part goes out again or is given up: its ack can no longer be timed.
    mutating func resent(_ tsn: UInt32) { sentAt[tsn] = nil }

    /// The cumulative ack of every part up to [acked]: it reached the socket at [arrivedNs] and was read at [processedNs].
    /// The sample of [acked], if it was sent once and not acked before.
    mutating func acked(_ acked: UInt32, arrivedNs: UInt64, processedNs: UInt64) -> Sample? {
        let sample = sentAt[acked].map { sent in
            Sample(networkMs: Self.milliseconds(from: sent, to: arrivedNs), queueMs: Self.milliseconds(from: arrivedNs, to: processedNs))
        }
        for tsn in sentAt.keys where Int32(bitPattern: acked &- tsn) >= 0 { sentAt[tsn] = nil }
        if let sample { add(sample.networkMs) }
        return sample
    }

    private mutating func add(_ sample: Double) {
        if ms < 0 {
            ms = sample
            varianceMs = sample / 2
        } else {
            varianceMs = varianceMs * 0.75 + abs(ms - sample) * 0.25
            ms = ms * 0.875 + sample * 0.125
        }
    }

    private static func milliseconds(from start: UInt64, to end: UInt64) -> Double {
        end > start ? Double(end - start) / 1_000_000 : 0
    }
}
