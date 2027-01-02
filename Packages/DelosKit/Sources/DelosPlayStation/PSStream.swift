import DelosCore
import Foundation

/// What a PlayStation stream reports. Called on the stream's own serial queue: hand work to other queues or actors from there.
public protocol PSStreamListener: AnyObject, Sendable {
    func psStreamStatus(_ text: String)
    /// STREAMINFO: the first profile's size, its parameter sets and the audio header.
    func psStreamInfo(width: Int, height: Int, videoHeader: [UInt8], audioHeader: [UInt8]?)
    /// Frames of another adaptive profile follow: its size and parameter sets.
    func psStreamProfile(width: Int, height: Int, videoHeader: [UInt8])
    func psStreamVideo(_ unit: PSVideoAccessUnit)
    /// A frame could not be rebuilt; a keyframe was requested.
    func psStreamVideoLost()
    func psStreamAudio(opus: [UInt8], frameIndex: Int)
    /// A copy of an earlier Opus unit that a later packet carries along (7.4), in case its own packet was lost.
    func psStreamAudioRepeat(opus: [UInt8], frameIndex: Int)
    /// Classic motor commands (data type 7 or 8).
    func psStreamRumble(left: Int, right: Int)
    /// The motor levels the DualSense haptics were reduced to (``PSHaptics``).
    func psStreamHapticsRumble(left: Int, right: Int)
    /// One unit of DualSense haptics as it came (signed 16-bit little-endian stereo PCM, 6 kHz), for a pad that plays the
    /// waveform itself.
    func psStreamHapticsWaveform(_ pcm: [UInt8])
    /// DualSense trigger effects (data type 11): mode and 10 parameter bytes per trigger.
    func psStreamTriggerEffects(leftMode: Int, rightMode: Int, left: [UInt8], right: [UInt8])
    func psStreamPadInfo(red: Int, green: Int, blue: Int, motionReset: Bool)
    func psStreamRtt(ms: Int, varianceMs: Int)
    /// The stream is over. [byConsole]: the console ended a running stream itself (rest mode, another device took over).
    func psStreamEnded(reason: String, byConsole: Bool)
    func psStreamConnectionStatus(poor: Bool)
    /// Console-reported quality; RTT units are unspecified, unlike psStreamRtt's measured milliseconds.
    func psStreamConnectionQuality(rtt: Double, targetKbps: Int)
    /// No packet for ``PSReconnect/silenceMs``: this stream is closed, its owner may open a new session
    /// (PsConnection.kt:351-352). Without an owner that does, the stream ends.
    func psStreamSilent()
}

public extension PSStreamListener {
    func psStreamConnectionStatus(poor: Bool) {}
    func psStreamConnectionQuality(rtt: Double, targetKbps: Int) {}
    func psStreamSilent() { psStreamEnded(reason: "No packets from the console for \(PSReconnect.silenceMs / 1000) seconds", byConsole: false) }
    func psStreamHapticsRumble(left: Int, right: Int) { psStreamRumble(left: left, right: right) }
    func psStreamHapticsWaveform(_ pcm: [UInt8]) {}
    func psStreamAudioRepeat(opus: [UInt8], frameIndex: Int) {}
}

public struct PSStreamError: Error, Sendable, CustomStringConvertible {
    public let description: String
    init(_ text: String) { description = text }
}

/// A received AV datagram after its MAC check and decryption (5.6).
struct PSAVPacket: Sendable {
    let video: Bool
    let packetIndex: Int
    let frameIndex: Int
    let unitIndex: Int
    let unitsInFrame: Int
    let fecOrAudioDesc: Int
    let codec: Int
    let adaptiveIndex: Int
    let audioMarker: Int
    let payload: [UInt8]

    /// Offset of the payload after the header, the AV header layout of Takion v9/v12 (5.6).
    static func payloadOffset(_ d: [UInt8], v12: Bool) -> Int {
        let nalu = d[0] & 0x10 != 0
        if d[0] & 0x0F == 2 { return nalu ? 0x18 : 0x15 }
        let base = nalu ? 0x16 : 0x13
        return v12 ? base + 1 : base
    }

    /// Checks the MAC and decrypts in place; `crypt` nil means the keys do not exist yet. Nil on a bad MAC or a short datagram.
    static func parse(_ d: inout [UInt8], v12: Bool, crypt: PSStreamCipher?, keyPosition: UInt64) -> PSAVPacket? {
        let length = d.count
        guard length >= 0x15 else { return nil }
        func u16(_ at: Int) -> Int { Int(d[at]) << 8 | Int(d[at + 1]) }
        func u32(_ at: Int) -> UInt32 { UInt32(d[at]) << 24 | UInt32(d[at + 1]) << 16 | UInt32(d[at + 2]) << 8 | UInt32(d[at + 3]) }
        let video = d[0] & 0x0F == 2
        let packetIndex = u16(1), frameIndex = u16(3)
        let unit = u32(5)
        let codec = Int(d[9])
        let start = payloadOffset(d, v12: v12)
        guard start <= length else { return nil }
        if let crypt {
            let mac = Array(d[0x0A..<0x0E])
            for i in 0x0A..<0x0E { d[i] = 0 }
            let expected = crypt.gmac(d, position: keyPosition)
            for i in 0..<4 { d[0x0A + i] = mac[i] }
            guard expected == mac else { return nil }
            crypt.apply(&d, range: start..<length, position: keyPosition + 16)
        }
        let marker = !video && v12 ? Int(d[start - 1]) : 0
        let payload = Array(d[start..<length])
        if video {
            return PSAVPacket(video: true, packetIndex: packetIndex, frameIndex: frameIndex, unitIndex: Int(unit >> 21),
                              unitsInFrame: Int((unit >> 10) & 0x7FF) + 1, fecOrAudioDesc: Int(unit & 0x3FF), codec: codec,
                              adaptiveIndex: Int(d[0x14]) >> 5, audioMarker: 0, payload: payload)
        }
        return PSAVPacket(video: false, packetIndex: packetIndex, frameIndex: frameIndex, unitIndex: Int(unit >> 24),
                          unitsInFrame: Int((unit >> 16) & 0xFF) + 1, fecOrAudioDesc: Int(unit & 0xFFFF), codec: codec,
                          adaptiveIndex: 0, audioMarker: marker, payload: payload)
    }
}

/// The stream connection on UDP 9296 (sections 5 and 6): Takion handshake, BIG/BANG with ECDH, STREAMINFO, then AV packets,
/// heartbeats, congestion reports and input feedback. One instance per session, as PsStream of DELOS for Android.
///
/// Concurrency: protocol state is confined to `queue`. The dedicated socket reader only hands off datagrams and updates
/// the lock-protected receive clock; it keeps draining the kernel buffer even while a listener or FEC blocks this queue.
public final class PSStream: @unchecked Sendable {
    public struct Options: Sendable {
        /// Ask for a keyframe whenever frames go missing, not only when one cannot be rebuilt.
        public var keyframeOnLoss = false
        /// A fixed bitrate: the reported loss is held at 3 % so sporadic Wi-Fi loss does not lower it.
        public var holdBitrate = true
        /// Automatic bitrate that follows the picture: only the loss FEC could not repair goes out.
        public var visibleLossOnly = false
        public init() {}
    }

    private let host: String
    /// Internet play (Remote/): the punched data socket, already connected to the console, instead of a new one to UDP 9296.
    private let connected: Int32?
    private let target: PSTarget
    private let sessionKey: String
    private let rpCrypt: RPCrypt
    private let request: PSStreamRequest
    private let options: Options
    private let v12: Bool
    private let queue = DispatchQueue(label: "delos.ps.stream", qos: .userInteractive)
    private var connection: PSUDPSocket?
    private var timers: [DispatchSourceTimer] = []
    private weak var listenerRef: (any PSStreamListener)?

    private let ownTag: UInt32 = { var t: UInt32 = 0; while t == 0 { t = UInt32.random(in: .min ... .max) }; return t }()
    private var consoleTag: UInt32 = 0
    private lazy var sendTsn: UInt32 = ownTag
    private var expectedTsn: UInt32 = 0
    private var sendPosition: UInt64 = 0
    private var receivePosition: UInt64 = 0
    private var gkSend: PSStreamCipher?
    private var gkReceive: PSStreamCipher?
    private let handshakeKey = SecureRandom.bytes(16)
    private let ecdh = PSECDH()
    private var unacked: [UInt32: (datagram: [UInt8], tries: Int)] = [:]
    private var roundTrip: PSRoundTrip
    private var running = false
    private var reorder: [UInt32: PSTakionPacket.Control] = [:]
    private var fragments: [UInt16: [UInt8]] = [:]
    private var fragmentType: [UInt16: Int] = [:]
    private var assembler: PSVideoAssembler
    private var recovery: PSVideoRecovery
    private var poorConnection = false
    private var profiles: [PSProtoMessage] = []
    private var profile = 0
    private var pendingStreamInfo: PSProtoMessage?
    private var feedbackSeq = 0, historySeq = 0
    private var state = PSControllerState()
    private var history: [[UInt8]] = []
    private var stateSentNs: UInt64 = 0
    private lazy var historyRepeats = PSHistoryRepeats(
        later: { [weak self] ms, task in self?.after(ms: ms, task) },
        send: { [weak self] in self?.sendHistory() })
    private var audioUnits = 0, audioRepeats = -1
    private var haptics = PSHaptics()
    private let receiveClock = NSLock()
    private var lastReceiveNs = DispatchTime.now().uptimeNanoseconds
    private var lastMediaNs = DispatchTime.now().uptimeNanoseconds
    private var micCounter = 0
    private var micOneBack: [UInt8]?, micTwoBack: [UInt8]?
    // The handshake's and BIG's waiters
    private let connectWaiter = PSStreamStartWaiter()
    private var closed = false
    private var handshakeToken: UInt64 = 0
    private var handshakeStep: CheckedContinuation<Void, Error>?
    private var bangWaiter: CheckedContinuation<PSProtoMessage, Error>?
    private var bang: PSProtoMessage?
    private var cookie: [UInt8]?

    /// Frames FEC repaired and frames lost since the stream started, for the statistics.
    private var repairedTotal = 0
    private var lostTotal = 0

    public func counters() async -> (repaired: Int, lost: Int) {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: (self.repairedTotal, self.lostTotal)) }
        }
    }

    public func estimatedRoundTrip() async -> (rtt: Duration, variance: Duration)? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.roundTrip.ms >= 0
                    ? (.milliseconds(self.roundTrip.ms), .milliseconds(self.roundTrip.varianceMs)) : nil)
            }
        }
    }

    init(host: String, target: PSTarget, sessionKey: String, rpCrypt: RPCrypt, request: PSStreamRequest,
                listener: any PSStreamListener, options: Options = Options(), connected: Int32? = nil) {
        self.host = host
        self.connected = connected
        self.target = target
        self.sessionKey = sessionKey
        self.rpCrypt = rpCrypt
        self.request = request
        self.options = options
        v12 = target.takionVersion >= 12
        roundTrip = PSRoundTrip(initialMs: Double(request.rttMs))
        recovery = PSVideoRecovery(hevc: request.codec != .h264)
        assembler = PSVideoAssembler(hevc: request.codec != .h264) { units, sources, parities in
            PSFEC.decode(&units, sources: sources, parities: parities)
        }
        listenerRef = listener
    }

    /// Replaces who gets the frames, sound and feedback (a parked session taken back); the current profile is announced again.
    public func setListener(_ listener: any PSStreamListener) {
        queue.async { self.listenerRef = listener; self.profile = -1 }
    }

    /// Milliseconds since the last datagram from the console.
    public var quietMs: UInt64 {
        receiveClock.withLock { (DispatchTime.now().uptimeNanoseconds - lastReceiveNs) / 1_000_000 }
    }

    private var listener: (any PSStreamListener)? { listenerRef }

    // MARK: - Start

    /// Connects, runs the Takion handshake and BIG/BANG, and starts the timers. Throws when the console does not answer.
    public func start() async throws {
        try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                try await startOnConnection()
                try Task.checkCancellation()
            } catch {
                await close()
                throw error
            }
        } onCancel: {
            self.queue.async { self.closeOnQueue(sayGoodbye: false) }
        }
    }

    private func startOnConnection() async throws {
        try await connectWaiter.wait(on: queue, timeout: 5) { [self] in
            guard !self.closed else {
                self.connectWaiter.finish(.failure(CancellationError()))
                return
            }
            do {
                let socket = try self.connected.map { PSUDPSocket(connected: $0, dontFragment: self.request.dontFragment) }
                    ?? PSUDPSocket(host: self.host, dontFragment: self.request.dontFragment)
                self.connection = socket
                self.running = true
                DiagLog.i("PlayStation", "UDP receive buffer: requested=\(PSUDPSocket.requestedReceiveBuffer) effective=\(socket.receiveBuffer) service=\(socket.serviceTypeSet ? "interactive-video" : "best-effort")")
                socket.start(on: self.queue, receivedAt: { [weak self] now in
                    guard let self else { return }
                    self.receiveClock.withLock { self.lastReceiveNs = now }
                }, receive: { [weak self] datagram, arrivedNs in
                    self?.receive(&datagram, arrivedNs: arrivedNs)
                })
                self.addTimer(every: .seconds(10)) { $0.logReceiveStatistics() }
                self.connectWaiter.finish(.success(()))
            } catch {
                self.connectWaiter.finish(.failure(error))
            }
        }
        try await handshake()
        let json = PSControlSession.launchSpecJSON(target: target, request: request, handshakeKey: handshakeKey)
        let big = PSControlSession.big(target: target, sessionKey: sessionKey,
                                       launchSpec: PSControlSession.launchSpecEncrypted(crypt: rpCrypt, json: json),
                                       ecdh: ecdh, handshakeKey: handshakeKey)
        let b: PSProtoMessage = try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard self.running else { cont.resume(throwing: CancellationError()); return }
                self.addTimer(every: .milliseconds(200)) { $0.resend() }
                self.sendMessage(channel: 1, dataType: 0, big)
                self.listener?.psStreamStatus("BIG sent, waiting for BANG")
                if let bang = self.bang { cont.resume(returning: bang); return }
                self.bangWaiter = cont
                self.queue.asyncAfter(deadline: .now() + 5) {
                    if let w = self.bangWaiter { self.bangWaiter = nil; w.resume(throwing: PSStreamError("no BANG from the console")) }
                }
            }
        }
        guard b.bool(3) == true, b.bool(4) == true else {
            throw PSStreamError("the console refused BIG (key \(String(describing: b.bool(3))), version \(String(describing: b.bool(4))))")
        }
        guard let consolePublic = b.bytes(8), let secret = ecdh.sharedSecret(consolePublic) else {
            throw PSStreamError("BANG without a valid public key")
        }
        try queue.sync {
            guard running else { throw CancellationError() }
            gkSend = PSStreamCipher(index: 2, handshakeKey: handshakeKey, secret: secret)
            gkReceive = PSStreamCipher(index: 3, handshakeKey: handshakeKey, secret: secret)
            listener?.psStreamStatus("BANG accepted, keys ready")
            if let info = pendingStreamInfo { pendingStreamInfo = nil; onStreamInfo(info) }
            addTimer(every: .seconds(1)) { $0.sendMessage(channel: 1, dataType: 0, PSMsg.simple(PSMsg.heartbeat)) }
            addTimer(every: .milliseconds(200)) { $0.sendCongestion() }
            // The state every 200 ms, and the button history with it, so a lost release cannot leave a button held (8.3);
            // a new button event is repeated sooner (PSHistoryRepeats)
            addTimer(every: .milliseconds(200)) { s in s.sendFeedbackState(); if !s.history.isEmpty { s.sendHistory() } }
            addTimer(every: .milliseconds(50)) { $0.stopIdleHaptics() }
            addTimer(every: .milliseconds(100)) { $0.repeatKeyframeRequest() }
            addTimer(every: .milliseconds(500)) { $0.watchdog() }
        }
    }

    private func addTimer(every interval: DispatchTimeInterval, _ body: @escaping @Sendable (PSStream) -> Void) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in if let self, self.running { body(self) } }
        t.resume()
        timers.append(t)
    }

    // MARK: - Takion

    private func handshake() async throws {
        for _ in 0..<3 where queue.sync(execute: { self.consoleTag }) == 0 {
            try Task.checkCancellation()
            try? await step(timeout: 5) { $0.send(PSTakionPacket.initialize(ownTag: $0.ownTag)) }
        }
        guard let cookie = queue.sync(execute: { self.consoleTag != 0 ? self.cookie : nil }) else { throw PSStreamError("no Takion INIT_ACK") }
        var acked = false
        for _ in 0..<3 where !acked {
            do {
                try Task.checkCancellation()
                try await step(timeout: 5) { $0.send(PSTakionPacket.cookie(consoleTag: $0.consoleTag, cookie: cookie)) }
                acked = true
            } catch {}
        }
        guard acked else { throw PSStreamError("no Takion COOKIE_ACK") }
    }

    /// Sends a handshake datagram and waits until the receive path finishes the step (or `timeout` seconds pass).
    private func step(timeout: Double, _ send: @escaping @Sendable (PSStream) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.running else { cont.resume(throwing: CancellationError()); return }
                self.handshakeToken &+= 1
                let token = self.handshakeToken
                self.handshakeStep = cont
                send(self)
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    guard token == self.handshakeToken else { return }
                    if let w = self.handshakeStep { self.handshakeStep = nil; w.resume(throwing: PSStreamError("timeout")) }
                }
            }
        }
    }

    private func finishStep() {
        handshakeToken &+= 1
        if let w = handshakeStep { handshakeStep = nil; w.resume() }
    }

    private func send(_ d: [UInt8]) {
        guard running else { return }
        connection?.send(d)
    }

    /// Advances the send key position by s + (s mod 16) and returns the position the packet uses (5.5).
    private func takePosition(_ s: Int) -> UInt64 {
        guard gkSend != nil else { return 0 }
        defer { sendPosition += UInt64(s + s % 16) }
        return sendPosition
    }

    /// Writes the GMAC of a CONTROL datagram (key position field zeroed for the computation).
    private func macControl(_ d: inout [UInt8], position: UInt64) {
        guard let gk = gkSend else { return }
        var copy = d
        for i in 5..<13 { copy[i] = 0 }
        let mac = gk.gmac(copy, position: position)
        for i in 0..<4 { d[5 + i] = mac[i] }
    }

    /// Sends a Takion message on `channel` (fragmented, reliable). Call on `queue`.
    private func sendMessage(channel: UInt16, dataType: UInt8, _ message: [UInt8]) {
        let parts = PSTakionPacket.fragments(message, mtu: min(request.mtuIn, request.mtuOut))
        for (i, part) in parts.enumerated() {
            let tsn = sendTsn
            sendTsn &+= 1
            let position = takePosition(part.data.count)
            let payload = PSTakionPacket.dataPayload(tsn: tsn, channel: channel, dataType: i == 0 ? dataType : nil, data: part.data)
            var d = PSTakionPacket.control(tag: consoleTag, keyPosition: UInt32(truncatingIfNeeded: position),
                                           chunkType: PSTakionPacket.chunkData, flags: part.flags, payload: payload)
            macControl(&d, position: position)
            unacked[tsn] = (d, 0)
            roundTrip.sent(tsn, at: DispatchTime.now().uptimeNanoseconds)
            send(d)
        }
    }

    /// How often an unacknowledged message goes out again, every 200 ms: 15 s (PsStream.MAX_RESENDS of DELOS for Android). The
    /// console delivers messages in their order, so one that was given up holds back all after it, keyframe requests too.
    /// chiaki-ng gives up after 25; this lasts longer than the silence after which a new session opens
    /// (``PSReconnect/silenceMs``), and still ends for a console that acknowledges nothing.
    static let maxResends = 75

    private func resend() {
        for (tsn, entry) in unacked {
            roundTrip.resent(tsn)
            if entry.tries >= Self.maxResends { unacked[tsn] = nil; continue }
            unacked[tsn] = (entry.datagram, entry.tries + 1)
            send(entry.datagram)
        }
    }

    /// The socket's only reference to [d], taken from the socket at [arrivedNs]: an AV packet is decrypted in place without a
    /// copy.
    private func receive(_ d: inout [UInt8], arrivedNs: UInt64) {
        guard running, !d.isEmpty else { return }
        switch d[0] & 0x0F {
        case 0: onControl(d, arrivedNs: arrivedNs)
        case 2, 3: onAV(&d)
        default: break
        }
    }

    private func logReceiveStatistics() {
        guard let stats = connection?.takeStatistics() else { return }
        // Darwin has no public per-socket UDP overflow counter; do not confuse protocol loss with kernel drops.
        DiagLog.i("PlayStation", "UDP receive 10 s: datagrams=\(stats.received) sent=\(stats.sent) socket-drops=unavailable processing-max-ms=\(Double(stats.maxProcessingNs) / 1_000_000) queue=\(stats.pending) queue-peak=\(stats.peakPending) queue-wait-max-ms=\(Double(stats.maxWaitNs) / 1_000_000) audio-control-wait-max-ms=\(Double(stats.maxPriorityWaitNs) / 1_000_000)")
        guard !stats.longGaps.isEmpty else { return }
        // Each silence over 20 ms as "<seconds since the previous one>:<length ms>", to show whether stalls are periodic
        var previous = stats.longGaps[0].endedNs
        let gaps = stats.longGaps.map { gap -> String in
            defer { previous = gap.endedNs }
            return String(format: "%.3f:%.0f", Double(gap.endedNs - previous) / 1e9, Double(gap.gapNs) / 1e6)
        }
        DiagLog.i("PlayStation", "UDP silences 10 s: count=\(stats.longGapCount) max-ms=\(Double(stats.maxGapNs) / 1e6) \(gaps.joined(separator: " "))")
    }

    private static func extend(_ low: UInt32, _ last: UInt64) -> UInt64 {
        var candidate = (last & ~0xFFFF_FFFF) | UInt64(low)
        if candidate + 0x8000_0000 < last { candidate += 0x1_0000_0000 }
        else if candidate > last + 0x8000_0000, candidate >= 0x1_0000_0000 { candidate -= 0x1_0000_0000 }
        return candidate
    }

    private func onControl(_ d: [UInt8], arrivedNs: UInt64) {
        guard let c = PSTakionPacket.parseControl(d) else { return }
        if consoleTag == 0 || cookie == nil, c.chunkType == PSTakionPacket.chunkInitAck, c.payload.count >= 48 {
            consoleTag = UInt32(c.payload[0]) << 24 | UInt32(c.payload[1]) << 16 | UInt32(c.payload[2]) << 8 | UInt32(c.payload[3])
            expectedTsn = consoleTag
            cookie = Array(c.payload[16..<48])
            finishStep()
            return
        }
        if c.chunkType == PSTakionPacket.chunkCookieAck { finishStep(); return }
        guard c.tag == ownTag else { return }
        if let gk = gkReceive {
            let position = Self.extend(c.keyPosition, receivePosition)
            var copy = d
            for i in 5..<13 { copy[i] = 0 }
            guard gk.gmac(copy, position: position) == Array(d[5..<9]) else { return }
            receivePosition = max(receivePosition, position)
        }
        switch c.chunkType {
        case PSTakionPacket.chunkData: onData(c)
        case PSTakionPacket.chunkDataAck where c.payload.count >= 4:
            let acked = UInt32(c.payload[0]) << 24 | UInt32(c.payload[1]) << 16 | UInt32(c.payload[2]) << 8 | UInt32(c.payload[3])
            for tsn in unacked.keys where Int32(bitPattern: acked &- tsn) >= 0 { unacked[tsn] = nil }
            guard let sample = roundTrip.acked(acked, arrivedNs: arrivedNs, processedNs: DispatchTime.now().uptimeNanoseconds) else { return }
            if sample.slow {
                DiagLog.i("PlayStation", String(format: "Round trip over %.0f ms: source=%@ network-ms=%.1f queue-wait-ms=%.1f",
                                                PSRoundTrip.slowMs, sample.source, sample.networkMs, sample.queueMs))
            }
            listener?.psStreamRtt(ms: Int(roundTrip.ms.rounded()), varianceMs: Int(roundTrip.varianceMs.rounded()))
        default: break
        }
    }

    private func onData(_ c: PSTakionPacket.Control) {
        guard c.payload.count >= 8 else { return }
        let tsn = UInt32(c.payload[0]) << 24 | UInt32(c.payload[1]) << 16 | UInt32(c.payload[2]) << 8 | UInt32(c.payload[3])
        let ahead = Int32(bitPattern: tsn &- expectedTsn)
        if ahead < 0 { sendAck(expectedTsn &- 1); return }
        if ahead >= 16 { return }
        reorder[tsn] = c
        var delivered = false
        while let next = reorder.removeValue(forKey: expectedTsn) {
            deliver(next)
            expectedTsn &+= 1
            delivered = true
        }
        if delivered { sendAck(expectedTsn &- 1) }
    }

    private func sendAck(_ tsn: UInt32) {
        let position = takePosition(29)
        var d = PSTakionPacket.dataAck(consoleTag: consoleTag, keyPosition: UInt32(truncatingIfNeeded: position), cumulativeTsn: tsn)
        macControl(&d, position: position)
        send(d)
    }

    private func deliver(_ c: PSTakionPacket.Control) {
        let channel = UInt16(c.payload[4]) << 8 | UInt16(c.payload[5])
        let data: [UInt8]
        if fragments[channel] == nil {
            guard c.payload.count >= 9 else { return }
            fragmentType[channel] = Int(c.payload[8])
            data = Array(c.payload[9...])
        } else {
            data = Array(c.payload[8...])
        }
        if c.flags & 1 == 0 { fragments[channel, default: []].append(contentsOf: data); return }
        let whole = (fragments.removeValue(forKey: channel) ?? []) + data
        let dataType = fragmentType.removeValue(forKey: channel) ?? 0
        switch dataType {
        case 0: if let m = try? PSProtoMessage(whole) { onMessage(m) }
        case 7:
            if let strength = PSHaptics.classicRumble(whole) {
                listener?.psStreamRumble(left: strength.left, right: strength.right)
            }
        case 9 where whole.count >= 25:
            listener?.psStreamPadInfo(red: Int(whole[9]), green: Int(whole[10]), blue: Int(whole[11]), motionReset: whole[12] != 0)
        case 9 where whole.count >= 17:
            listener?.psStreamPadInfo(red: Int(whole[1]), green: Int(whole[2]), blue: Int(whole[3]), motionReset: whole[4] != 0)
        case 11 where whole.count >= 25:
            listener?.psStreamTriggerEffects(leftMode: Int(whole[1]), rightMode: Int(whole[2]), left: Array(whole[5..<15]),
                                             right: Array(whole[15..<25]))
        default: break
        }
    }

    private func onMessage(_ m: PSProtoMessage) {
        switch m.uint(1) {
        case PSMsg.bang:
            guard let b = try? m.message(3) else { return }
            bang = b
            if let w = bangWaiter { bangWaiter = nil; w.resume(returning: b) }
        case PSMsg.streamInfo:
            guard let info = try? m.message(15) else { return }
            if gkReceive == nil { pendingStreamInfo = info } else { onStreamInfo(info) }
        case PSMsg.disconnect:
            let reason = (try? m.message(10))?.string(1) ?? "disconnected"
            // Before the console described the stream there was none to end: the start failed
            endOnQueue(reason: reason, byConsole: !profiles.isEmpty)
        case PSMsg.connectionQuality:
            if let quality = try? m.message(17) {
                listener?.psStreamConnectionQuality(rtt: quality.double(5) ?? -1, targetKbps: Int(clamping: quality.uint(1) ?? 0))
            }
        default: break
        }
    }

    private func onStreamInfo(_ info: PSProtoMessage) {
        guard let all = try? info.messages(1), let first = all.first else { return }
        profiles = all
        profile = 0
        assembler.setParameterSets(first.bytes(3) ?? [])
        recovery.parameterSets(first.bytes(3) ?? [])
        lastMediaNs = DispatchTime.now().uptimeNanoseconds
        listener?.psStreamInfo(width: Int(first.uint(1) ?? 0), height: Int(first.uint(2) ?? 0),
                               videoHeader: first.bytes(3) ?? [], audioHeader: info.bytes(2))
        sendMessage(channel: 9, dataType: 0, PSMsg.simple(PSMsg.streamInfoAck))
        let controller = PSProtoWriter().bool(2, true).uint(3, target.isPS5 ? 6 : 2)
        sendMessage(channel: 1, dataType: 0, PSProtoWriter().uint(1, PSMsg.controllerConnection).message(22, controller).toByteArray())
        let mic: [UInt8] = [1, 16, 0, 0, 0xBB, 0x80, 0, 0, 1, 0xE0, 0, 0, 0, 1]
        sendMessage(channel: 1, dataType: 0,
                    PSProtoWriter().uint(1, PSMsg.streamInfo).message(15, PSProtoWriter().bytes(2, mic)).toByteArray())
    }

    private func onAV(_ d: inout [UInt8]) {
        guard d.count >= 0x12 else { return }
        let low = UInt32(d[0x0E]) << 24 | UInt32(d[0x0F]) << 16 | UInt32(d[0x10]) << 8 | UInt32(d[0x11])
        let position = Self.extend(low, receivePosition)
        guard let packet = PSAVPacket.parse(&d, v12: v12, crypt: gkReceive, keyPosition: position) else { return }
        guard gkReceive != nil else { return }
        receivePosition = max(receivePosition, position)
        if packet.video {
            if packet.adaptiveIndex != profile, !assembler.isOlder(packet.frameIndex) { switchProfile(packet.adaptiveIndex) }
            let unit = PSVideoAssembler.Unit(frameIndex: packet.frameIndex, unitIndex: packet.unitIndex, unitsInFrame: packet.unitsInFrame,
                                             fecUnits: packet.fecOrAudioDesc, adaptiveIndex: packet.adaptiveIndex, payload: packet.payload)
            for result in assembler.add(unit) {
                switch result {
                case .frame(let frame):
                    lastMediaNs = DispatchTime.now().uptimeNanoseconds
                    if frame.recovered { repairedTotal += 1 }
                    if let accepted = recovery.accept(frame) { listener?.psStreamVideo(accepted) }
                    repeatKeyframeRequest()
                case .lost(let from, let to):
                    lostTotal += 1
                    recovery.lost()
                    DiagLog.w("PlayStation", "video loss \(from)..\(to), \(recovery.isBridging ? "bridging" : "waiting")")
                    corrupt(from: from, to: to)
                    repeatKeyframeRequest()
                    listener?.psStreamVideoLost()
                }
            }
            // Whole frames missing: CORRUPTFRAME tells the console not to reference them; with keyframe-on-loss it starts over
            if let (a, b) = assembler.takeLoss() {
                lostTotal += assembler.neverCame
                if options.keyframeOnLoss {
                    recovery.lost()
                    DiagLog.w("PlayStation", "video loss \(a)..\(b), \(recovery.isBridging ? "bridging" : "waiting")")
                    corrupt(from: a, to: b)
                    repeatKeyframeRequest()
                    listener?.psStreamVideoLost()
                } else { corrupt(from: a, to: b) }
            }
        } else if packet.audioMarker == 2 {
            onHaptics(packet.payload)
        } else {
            audioUnits += 1
            let size = packet.fecOrAudioDesc >> 8, sources = packet.fecOrAudioDesc & 0xF
                    lastMediaNs = DispatchTime.now().uptimeNanoseconds
            let repeats = (packet.fecOrAudioDesc >> 4) & 0xF
            if repeats != audioRepeats {
                audioRepeats = repeats
                DiagLog.i("PlayStation", "Audio packets: \(sources) new units, \(repeats) repeated, \(size) bytes each")
            }
            func unit(_ i: Int) -> [UInt8]? {
                size > 0 && (i + 1) * size <= packet.payload.count ? Array(packet.payload[(i * size)..<((i + 1) * size)]) : nil
            }
            // The repeated units are older than the new ones: they go first, before a missing one is concealed
            for j in 0..<repeats {
                if let copy = unit(sources + j) { listener?.psStreamAudioRepeat(opus: copy, frameIndex: packet.frameIndex - repeats + j) }
            }
            for i in 0..<sources {
                if let new = unit(i) { listener?.psStreamAudio(opus: new, frameIndex: packet.frameIndex + i) }
            }
        }
    }

    /// Frames of another adaptive profile: its size and parameter sets go to the listener first (7.2).
    private func switchProfile(_ index: Int) {
        profile = index
        guard profiles.indices.contains(index) else { return }
        let p = profiles[index]
        assembler.setParameterSets(p.bytes(3) ?? [])
        recovery.parameterSets(p.bytes(3) ?? [])
        listener?.psStreamProfile(width: Int(p.uint(1) ?? 0), height: Int(p.uint(2) ?? 0), videoHeader: p.bytes(3) ?? [])
    }

    private func onHaptics(_ pcm: [UInt8]) {
        let now = ProcessInfo.processInfo.systemUptime * 1000
        guard let update = haptics.receive(pcm, nowMilliseconds: now) else { return }
        // PsStream.kt:165 logs the first valid unit, including silent units, independently of changed strengths.
        if update.first { DiagLog.i("PlayStation", "First DualSense haptics unit: \(pcm.count) bytes") }
        listener?.psStreamHapticsWaveform(pcm)
        if let strength = update.strength {
            listener?.psStreamHapticsRumble(left: strength.left, right: strength.right)
        }
        logHapticsPeak(now: now)
    }

    /// Haptics that stopped arriving stop the motors after 100 ms.
    private func stopIdleHaptics() {
        let now = ProcessInfo.processInfo.systemUptime * 1000
        if let strength = haptics.stopIfIdle(nowMilliseconds: now) {
            listener?.psStreamHapticsRumble(left: strength.left, right: strength.right)
        }
        logHapticsPeak(now: now)
    }

    private func logHapticsPeak(now: Double) {
        if let peak = haptics.takeDiagnosticPeak(nowMilliseconds: now) {
            DiagLog.i("PlayStation", "DualSense haptics peak: \(peak)/255")
        }
    }

    private func corrupt(from: Int, to: Int) {
        sendMessage(channel: 2, dataType: 0, PSProtoWriter().uint(1, PSMsg.corruptFrame)
            .message(6, PSProtoWriter().uint(1, UInt64(from)).uint(2, UInt64(to))).toByteArray())
    }

    /// An empty datagram to the console: keeps a power-saving Wi-Fi radio awake between frames ("prevent packet loss",
    /// PsStream.kt:448-449).
    public func ping() {
        queue.async { self.send([]) }
    }

    /// Asks the console for a keyframe now (the decoder lost its reference).
    public func requestKeyframe(rewrittenPictureRejected: Bool = false) {
        queue.async {
            guard self.running else { return }
            self.recovery.decoderRejected(rewritten: rewrittenPictureRejected)
            self.assembler.requestKeyframe()
            self.repeatKeyframeRequest()
        }
    }

    private func repeatKeyframeRequest() {
        guard gkSend != nil, recovery.shouldRequest(nowMs: DispatchTime.now().uptimeNanoseconds / 1_000_000) else { return }
        sendMessage(channel: 2, dataType: 0, PSMsg.simple(PSMsg.idrRequest))
    }

    private func watchdog() {
        let quiet = (DispatchTime.now().uptimeNanoseconds - lastMediaNs) / 1_000_000
        let decision = PSStreamWatchdog.decision(quietMs: max(quietMs, quiet))
        let poor = decision != .healthy
        if poor != poorConnection {
            poorConnection = poor
            listener?.psStreamConnectionStatus(poor: poor)
        }
        if decision == .silent { silentOnQueue() }
    }

    /// Ends the stream for a reason of ctrl's; notification precedes listener teardown.
    public func terminate(reason: String) {
        queue.async { self.endOnQueue(reason: reason, byConsole: false) }
    }

    private func endOnQueue(reason: String, byConsole: Bool) {
        guard running else { return }
        listener?.psStreamEnded(reason: reason, byConsole: byConsole)
        closeOnQueue(sayGoodbye: false)
    }

    private func silentOnQueue() {
        guard running else { return }
        listener?.psStreamSilent()
        closeOnQueue(sayGoodbye: false)
    }

    private func sendCongestion() {
        guard let gk = gkSend else { return }
        let stats = assembler.takeStatistics()
        let received = stats.received + audioUnits
        audioUnits = 0
        let lost: Int
        if options.holdBitrate { lost = min(stats.lost, received * 3 / 100) }
        else if options.visibleLossOnly { lost = stats.visible }
        else { lost = stats.lost }
        let position = takePosition(15)
        var d: [UInt8] = [5, 0, 0]
        d += [UInt8(truncatingIfNeeded: min(received, 0xFFFF) >> 8), UInt8(truncatingIfNeeded: min(received, 0xFFFF))]
        d += [UInt8(truncatingIfNeeded: min(lost, 0xFFFF) >> 8), UInt8(truncatingIfNeeded: min(lost, 0xFFFF))]
        d += [0, 0, 0, 0, 0, 0, 0, 0]
        let mac = gk.gmac(d, position: position)
        for i in 0..<4 { d[7 + i] = mac[i] }
        let p = UInt32(truncatingIfNeeded: position)
        d[11] = UInt8(p >> 24); d[12] = UInt8(truncatingIfNeeded: p >> 16); d[13] = UInt8(truncatingIfNeeded: p >> 8); d[14] = UInt8(truncatingIfNeeded: p)
        send(d)
    }

    // MARK: - Input

    /// Sends the new controller state: buttons, triggers and touch as history events, sticks and motion as the state packet.
    public func updateController(_ new: PSControllerState) {
        queue.async { self.applyController(new) }
    }

    private func applyController(_ new: PSControllerState) {
        let events = PSFeedback.events(old: state, new: new)
        let sticksChanged = new.lx != state.lx || new.ly != state.ly || new.rx != state.rx || new.ry != state.ry
        var a = new, b = state
        a.buttons = 0; a.l2 = 0; a.r2 = 0; a.touches = []
        b.buttons = 0; b.l2 = 0; b.r2 = 0; b.touches = []
        let motionChanged = !sticksChanged && a != b
        state = new
        if !events.isEmpty {
            for e in events { history.insert(e, at: 0); historySeq += 1 }
            if history.count > 8 { history.removeLast(history.count - 8) }
            sendHistory()
            historyRepeats.sent()
        }
        let now = DispatchTime.now().uptimeNanoseconds
        if sticksChanged || (motionChanged && now - stateSentNs >= Self.motionSendNs) { stateSentNs = now; sendFeedbackState() }
    }

    /// Runs `task` on the queue unless the stream is closed by then.
    private func after(ms: Int, _ task: @escaping () -> Void) {
        nonisolated(unsafe) let task = task
        queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { [weak self] in if self?.closed == false { task() } }
    }

    private func sendFeedbackState() {
        guard let gk = gkSend else { return }
        sendFeedback(type: 6, seq: feedbackSeq & 0xFFFF, countMinusOne: 0, body: PSFeedback.state(state, v12: v12), gk: gk)
        feedbackSeq += 1
    }

    private func sendHistory() {
        guard let gk = gkSend, !history.isEmpty else { return }
        sendFeedback(type: 1, seq: historySeq & 0xFFFF, countMinusOne: history.count - 1, body: history.flatMap { $0 }, gk: gk)
    }

    private func sendFeedback(type: UInt8, seq: Int, countMinusOne: Int, body: [UInt8], gk: PSStreamCipher) {
        let position = takePosition(body.count + 16)
        var enc = body
        gk.apply(&enc, range: 0..<enc.count, position: position + 16)
        let p = UInt32(truncatingIfNeeded: position)
        var d: [UInt8] = [type, UInt8(truncatingIfNeeded: seq >> 8), UInt8(truncatingIfNeeded: seq), UInt8(truncatingIfNeeded: countMinusOne),
                          UInt8(p >> 24), UInt8(truncatingIfNeeded: p >> 16), UInt8(truncatingIfNeeded: p >> 8), UInt8(truncatingIfNeeded: p),
                          0, 0, 0, 0]
        d += enc
        let mac = gk.gmac(d, position: position)
        for i in 0..<4 { d[8 + i] = mac[i] }
        send(d)
    }

    /// One 40-byte Opus frame of the microphone as an AUDIO datagram (8.5): the newest frame, then the one two back and the one
    /// before it, encrypted at key position + 16 and authenticated with the GMAC.
    public func sendMicrophone(_ frame: [UInt8]) {
        queue.async {
            guard let gk = self.gkSend else { return }
            let oneBack = self.micOneBack ?? frame, twoBack = self.micTwoBack ?? frame
            self.micTwoBack = oneBack
            self.micOneBack = frame
            var payload = frame + twoBack + oneBack
            let position = self.takePosition(payload.count + 16)
            gk.apply(&payload, range: 0..<payload.count, position: position + 16)
            let counter = self.micCounter
            self.micCounter += 1
            let p = UInt32(truncatingIfNeeded: position)
            var d: [UInt8] = [3, UInt8(truncatingIfNeeded: counter >> 8), UInt8(truncatingIfNeeded: counter),
                              UInt8(truncatingIfNeeded: (counter + 1) >> 8), UInt8(truncatingIfNeeded: counter + 1),
                              0, 2, 0x28, 0x21, 5, 0, 0, 0, 0,
                              UInt8(p >> 24), UInt8(truncatingIfNeeded: p >> 16), UInt8(truncatingIfNeeded: p >> 8), UInt8(truncatingIfNeeded: p), 0]
            if self.v12 { d.append(0) }
            d += payload
            let mac = gk.gmac(d, position: position)
            for i in 0..<4 { d[0x0A + i] = mac[i] }
            self.send(d)
        }
    }

    // MARK: - End

    /// Says goodbye to the console and closes the connection.
    public func close() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.closeOnQueue(sayGoodbye: true)
                continuation.resume()
            }
        }
    }

    private func closeOnQueue(sayGoodbye: Bool) {
        closed = true
        if running, sayGoodbye {
            sendMessage(channel: 1, dataType: 0, PSProtoWriter().uint(1, PSMsg.disconnect)
                .message(10, PSProtoWriter().string(1, "Client Disconnecting")).toByteArray())
        }
        running = false
        timers.forEach { $0.cancel() }
        timers.removeAll()
        listenerRef = nil
        handshakeToken &+= 1
        connectWaiter.finish(.failure(CancellationError()))
        connection?.stop()
        connection = nil
        if let w = bangWaiter { bangWaiter = nil; w.resume(throwing: PSStreamError("closed")) }
        if let w = handshakeStep { handshakeStep = nil; w.resume(throwing: PSStreamError("closed")) }
    }

    /// Motion-only controller state goes out at most this often.
    private static let motionSendNs: UInt64 = 4_000_000
}
