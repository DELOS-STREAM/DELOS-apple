#if DELOS_XBOX
/// Where the secured connection is (xs_transport.h, xs_state).
package enum XboxLink: String, Sendable, CaseIterable {
    case checking = "CHECKING"
    case pathFound = "PATH_FOUND"
    case secured = "SECURED"
    case connected = "CONNECTED"
    case disconnected = "DISCONNECTED"
    case failed = "FAILED"
    case closed = "CLOSED"
}

/// A picture size as the video's own parameter set states it.
package struct XboxPicture: Hashable, Sendable, CustomStringConvertible {
    package let width: Int
    package let height: Int
    package var description: String { "\(width) × \(height)" }
}

/// A controller as the `input` channel takes it (protocol 9.3): `buttons` are ``XboxButton`` masks, triggers 0..65535, sticks with up positive.
struct XboxPad: Equatable, Sendable {
    var buttons: UInt16 = 0
    var leftTrigger: UInt16 = 0
    var rightTrigger: UInt16 = 0
    var leftX: Int16 = 0
    var leftY: Int16 = 0
    var rightX: Int16 = 0
    var rightY: Int16 = 0
}

enum XboxButton {
    static let xbox: UInt16 = 0x0002
    static let menu: UInt16 = 0x0004
    static let view: UInt16 = 0x0008
    static let a: UInt16 = 0x0010
    static let b: UInt16 = 0x0020
    static let x: UInt16 = 0x0040
    static let y: UInt16 = 0x0080
    static let up: UInt16 = 0x0100
    static let down: UInt16 = 0x0200
    static let left: UInt16 = 0x0400
    static let right: UInt16 = 0x0800
    static let lb: UInt16 = 0x1000
    static let rb: UInt16 = 0x2000
    static let ls: UInt16 = 0x4000
    static let rs: UInt16 = 0x8000
}

/// A rumble of the console (9.6): the four motors in percent, for `durationMs`; then a pause of `delayMs` and again, `repeats` times.
struct XboxRumble: Equatable, Sendable {
    var pad = 0
    var left = 0
    var right = 0
    var leftTrigger = 0
    var rightTrigger = 0
    var durationMs = 0
    var delayMs = 0
    var repeats = 0
}

/// What went out on the `input` channel since the start (xs_input.h, xs_input_totals), and the rumbles that came back.
struct XboxInputCounts: Equatable, Sendable {
    var metadata = 0
    var reports = 0
    var heartbeats = 0
    var failures = 0
    var restarts = 0
    var times = 0
    var rumbles = 0
}

/// What measured the round trip (xs_rtp.h, xs_round_trip_source): the console's answers to our reports, packets it had to repeat, or its
/// acknowledgements on the data channels.
enum XboxRttSource: UInt32, Sendable, CustomStringConvertible {
    case none, report, repair, channels
    var description: String { ["NONE", "REPORT", "REPAIR", "CHANNELS"][Int(rawValue)] }
}

/// What the transport counted in one second, and since the start (xs_transport.h, xs_second).
struct XboxSecond: Equatable, Sendable {
    var number = 0
    var durationMs = 1000
    var frames = 0
    var videoBytes = 0
    var packetsLost = 0
    var audioPackets = 0
    var audioPacketsTotal = 0
    var unknownPacketsTotal = 0
    var keyframeRequestsTotal = 0
    var nacksTotal = 0
    var packetsTotal = 0
    var bytesTotal = 0
    var framesTotal = 0
    var framesDamagedTotal = 0
    var packetsLostTotal = 0
    var packetsRecoveredTotal = 0
    var keyframesTotal = 0
    var firstPicture: XboxPicture?
    var picture: XboxPicture?
    var profile = 0
    var level = 0
    var pictureChanges = 0
    var input = XboxInputCounts()
    /// The round trip; -1 while unknown.
    var rttMs = -1
    var bitsAsked = 0
    /// How often pictures were left out until the next keyframe, and how many reached the decoder.
    var waitsTotal = 0
    var picturesTotal = 0
    var rttSource = XboxRttSource.none
    /// How often the queue was thrown away because the decoder was behind, and how often the decoder asked for a keyframe.
    var behindTotal = 0
    var refusedTotal = 0
    /// In this second: the most pictures waiting, the longest the decoder held one, and the longest time between two by the console's clock.
    var queueMost = 0
    var submitMostMs = 0
    var gapMostMs = 0
    /// Packets that came after they were given up, those that came a second time, and the repaired ones the picture stood still for.
    var packetsLateTotal = 0
    var packetsTwiceTotal = 0
    var packetsSlowTotal = 0

    var framesPerSecond: Double { Double(frames) * 1000 / Double(max(1, durationMs)) }
    var megabits: Double { Double(videoBytes) * 8 / 1000 / Double(max(1, durationMs)) }
}

/// What the transport tells, from its own threads.
enum XboxEvent: Sendable {
    case link(XboxLink)
    case localCandidate(XboxCandidate)
    case localCandidatesComplete
    case channelOpen(String)
    case channelText(label: String, text: String)
    case second(XboxSecond)
    case rumble(XboxRumble)
    /// The input had been dead and runs again: the controllers have to be announced anew (9.7).
    case inputRevived
    /// The player's controllers, one bit each (``XboxRun/controllers(_:)``).
    case controllers(Int)
    /// Another picture to ask for (``XboxRun/ask(_:)``).
    case wanted(XboxWantedPicture)
}

/// One whole H.264 picture (xs_transport.h, xs_picture).
struct XboxVideoFrame {
    /// The access unit in Annex B, a keyframe's with its parameter sets first. Its storage is used again: keep nothing of it beyond the call that
    /// brings it.
    let data: [UInt8]
    let keyframe: Bool
    let width: Int
    let height: Int
    let number: Int
    /// When its first and its last packet came: microseconds of `CLOCK_MONOTONIC_RAW`, the clock of C++'s `steady_clock` here.
    let firstUs: Int64
    let completeUs: Int64
}

/// Where the media of a stream goes; called from the transport's threads.
protocol XboxMedia: AnyObject, Sendable {
    /// False when the decoder needs a keyframe before it can go on.
    func picture(_ frame: XboxVideoFrame) -> Bool

    /// One Opus packet, in the order of arrival. Must not block.
    func audio(_ packet: UnsafeBufferPointer<UInt8>, _ sequence: Int)
}

/// The media sections of the offer, as the transport's tracks take them, and how the stream wants its media.
struct XboxTransportRequest: Sendable {
    let audioSection: String
    let videoSection: String
    let settings: XboxStreamSettings
}

/// The secured connection to a console (ICE, DTLS, SRTP, SCTP); ``XboxCloseable/close()`` ends it and all events.
protocol XboxTransport: XboxChannelPort, XboxCloseable {
    /// The library's own offer, from which DELOS takes the connection's credentials; nil when it failed.
    func offer() -> String?
    /// The newest state of a controller that ``XboxChannelPort/setController(_:present:)`` said is there; the transport sends it.
    func controller(_ index: Int, _ pad: XboxPad)
    /// How long the decoder takes on average, for the picture times the service watches (9.4).
    func decodeTime(_ ms: Int)
    /// One small packet to the console: often enough, it keeps a sleepy Wi-Fi radio awake.
    func keepAwake()
    func setAnswer(_ sdp: String) -> Bool
    func addCandidate(_ candidate: XboxCandidate) -> Bool
    /// Our and the console's candidate of the path in use.
    func selectedPath() -> (ours: XboxCandidate, theirs: XboxCandidate)?
}

/// Opens a transport for a request; without ``XboxMedia`` it only counts. Nil when it cannot.
typealias XboxTransportFactory = @Sendable (_ request: XboxTransportRequest, _ media: (any XboxMedia)?,
                                            _ events: @escaping @Sendable (XboxEvent) -> Void) -> (any XboxTransport)?
#endif
