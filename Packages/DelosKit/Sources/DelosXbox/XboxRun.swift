#if DELOS_XBOX
import Foundation

/// One connected stream of a started session (XboxRun.kt): the offer and the answer, the way to the console, the channels, and then the events
/// until the end. ``run()`` blocks and belongs to one thread; its ``XboxStop`` stops the stream. ``controllers(_:)`` and ``controller(_:_:)`` come
/// from any thread.
final class XboxRun: @unchecked Sendable {
    /// What the stream tells, on the thread of ``run()``; an error ends it.
    struct Listener {
        var stage: (XboxStage) -> Void = { _ in }
        var second: (XboxSecond) throws(XboxException) -> Void = { _ in }
        var rumble: (XboxRumble) -> Void = { _ in }
        /// The service will end the stream soon because nobody plays.
        var idle: () -> Void = {}
    }

    private let session: XboxSession
    private let settings: XboxStreamSettings
    private let transports: XboxTransportFactory
    private let media: (any XboxMedia)?
    private let store: any XboxStore
    private let clock: any XboxClock
    private let log: XboxLog
    private let uuid: () -> String
    private let report: XboxReport
    private let listener: Listener

    private let inbox = BlockingQueue<XboxEvent>()
    private var local: [XboxCandidate] = []
    private var localComplete = false
    private var tried: Set<String> = []
    private var pathFoundAt: Int64?
    private var keyframeRequests = 0
    private var channels: XboxChannels!
    private var quality: XboxQualityWatch

    /// Guards the newest state of every controller, for one the transport does not know yet, and the transport.
    private let lock = NSLock()
    private var pads: [XboxPad?] = Array(repeating: nil, count: XboxChannels.maxControllers)
    private var transport: (any XboxTransport)?

    init(session: XboxSession, settings: XboxStreamSettings, transports: @escaping XboxTransportFactory, media: (any XboxMedia)?, store: any XboxStore,
         clock: any XboxClock, log: XboxLog, uuid: @escaping () -> String = { UUID().uuidString.lowercased() }, report: XboxReport, listener: Listener) {
        (self.session, self.settings, self.transports, self.media, self.store) = (session, settings, transports, media, store)
        (self.clock, self.log, self.uuid, self.report, self.listener) = (clock, log, uuid, report, listener)
        quality = XboxQualityWatch(settings.picture, log)
    }

    func run() throws(XboxException) {
        listener.stage(.negotiating)
        let request = XboxTransportRequest(audioSection: XboxOffer.audioSection(), videoSection: XboxOffer.videoSection(settings.offer, settings.bitsPerSecond),
                                           settings: settings)
        guard let opened = transports(request, media, { [inbox] in inbox.put($0) }) else { throw XboxException(.transport, "transport") }
        defer { opened.close() }
        channels = XboxChannels(opened, store.installID, uuid, log, settings.picture, cloud: session.isCloud)
        if settings.withInput { channels.controller(0, present: true) }
        lock.withLock {
            transport = opened
            if let pad = pads[0] { opened.controller(0, pad) }
        }
        defer { lock.withLock { transport = nil } }
        try negotiate(opened)
        listener.stage(.connecting)
        try connect(opened)
        listener.stage(.streaming)
        try stream()
    }

    /// The controllers that are there now, one bit each. The first one always is: the screen and the device's own controls play as it.
    func controllers(_ mask: Int) { if settings.withInput { inbox.put(.controllers(mask | 1)) } }

    func controller(_ index: Int, _ pad: XboxPad) {
        guard settings.withInput else { return }
        lock.withLock {
            guard pads.indices.contains(index) else { return }
            pads[index] = pad
            transport?.controller(index, pad)
        }
    }

    /// Asks the running stream for another picture (this device's decoder refused the one that came).
    func ask(_ picture: XboxWantedPicture) { inbox.put(.wanted(picture)) }

    func keepAwake() { lock.withLock { transport }?.keepAwake() }
    func decodeTime(_ ms: Int) { lock.withLock { transport }?.decodeTime(ms) }

    private func negotiate(_ transport: any XboxTransport) throws(XboxException) {
        guard let own = transport.offer().map(XboxDescription.init), let fragment = own.usernameFragment else { throw XboxException(.transport, "offer") }
        func bare(_ fingerprint: String?) -> String { fingerprint?.split(separator: " ").last.map(String.init) ?? "" }
        let peer = XboxLocalPeer(usernameFragment: fragment, password: own.password ?? "", fingerprint: bare(own.fingerprint), sessionID: own.sessionID ?? "1")
        log.hide(peer.usernameFragment, peer.password, peer.fingerprint, peer.sessionID)
        let offer = XboxOffer.build(settings.offer, settings.bitsPerSecond, peer)
        XboxDescription(offer).redacted().forEach { log.line("offer: \($0)") }

        let exchange = try session.exchangeOffer(offer)
        let sdp = exchange.text("sdp")!
        let answer = XboxDescription(sdp)
        log.hide(answer.usernameFragment, answer.password, bare(answer.fingerprint), answer.sessionID)
        answer.redacted().forEach { log.line("answer: \($0)") }
        report.answer = answer.media.map { $0.summary() }
        report.channelVersions = XboxExchange.channelVersions(exchange)
        if let problem = answer.problem() { throw XboxException(.refused, "answer", 200, problem) }
        if !transport.setAnswer(sdp) { throw XboxException(.unreadable, "answer", 200, "not_accepted_by_transport") }

        let until = clock.now() + Self.gatherLimitMs
        while !localComplete && clock.now() < until { try next(until) }
        report.localCandidates = local.map(\.kind)
        try session.sendCandidates(local, peer.usernameFragment)
    }

    private func connect(_ transport: any XboxTransport) throws(XboxException) {
        let ipv6 = local.contains { XboxAddress.routedIPv6($0.address) }
        let configuration = try session.configuration()
        // The console's or the cloud server's own addresses; a device without IPv6 may get no other that it can reach
        if let details = configuration?.child("serverDetails") { offerCandidates(transport, XboxCandidates.fromConfiguration(details), ipv6) }
        let startedAt = clock.now()
        var nextPoll = startedAt
        var complete = false
        var seen: Set<String> = []
        while !report.links.contains(.secured) {
            let now = clock.now()
            if let pathFoundAt {
                if now - pathFoundAt >= Self.secureLimitMs { throw XboxException(.notSecured, "secured connection") }
            } else if now - startedAt >= Self.pathLimitMs {
                throw XboxException(.noPath, "network path")
            }
            if !complete && now >= nextPoll {
                if let batch = try session.candidates() {
                    for candidate in batch.candidates where !tried.contains(candidate.text) && seen.insert(candidate.text).inserted {
                        report.remoteCandidates.append(candidate.placeholder ? "\(candidate.kind) (placeholder)" : candidate.kind)
                    }
                    // All are tried at once, a placeholder too: the checks find the one that answers. A real one may still follow a placeholder
                    offerCandidates(transport, batch.candidates, ipv6)
                    complete = batch.complete && (batch.candidates.contains { !$0.placeholder } || now - startedAt >= Self.placeholderLimitMs)
                }
                nextPoll = now + Self.candidatesEveryMs
            }
            try next(now + Self.candidatesEveryMs)
        }
        let path = transport.selectedPath()
        report.path = path.map { "\($0.ours.kind) → \($0.theirs.kind)" }
        log.line("connected: \(report.path ?? "path unknown")\(path.map { ", port \($0.theirs.port)" } ?? "")")
    }

    private func offerCandidates(_ transport: any XboxTransport, _ remote: [XboxCandidate], _ ipv6: Bool) {
        remote.forEach { tried.insert($0.text) }
        for candidate in XboxCandidates.expand(remote, ipv6: ipv6) where tried.insert("\(candidate.address) \(candidate.port)").inserted {
            let taken = transport.addCandidate(candidate)
            if taken { report.triedCandidates.append(candidate.kind) }
            log.line("candidate: \(candidate.kind)\(taken ? "" : ", not accepted")")
        }
    }

    private func stream() throws(XboxException) {
        let from = clock.now()
        let until = settings.seconds.map { from + Int64($0) * 1000 + Self.countGraceMs } ?? .max
        var heard = from
        var packets = 0
        while report.counted < settings.seconds ?? .max && clock.now() < until {
            try next(until)
            if let reason = channels.endReason ?? session.ended {
                report.endReason = reason
                throw XboxException(.endedByService, "stream", nil, reason)
            }
            let now = report.last.map { $0.packetsTotal + $0.audioPacketsTotal } ?? 0
            if now != packets { packets = now; heard = clock.now() }
            guard settings.seconds == nil else { continue }
            // A connection the transport still holds for alive although nothing comes over it
            if clock.now() - heard >= Self.silenceLimitMs { throw XboxException(.connectionLost, "stream", nil, "silence") }
            // Picture and sound, but nothing the player presses gets there
            if !channels.ready && clock.now() - from >= Self.channelsLimitMs { throw XboxException(.connectionLost, "channels", nil, "not_ready") }
        }
        report.channelsReady = channels.ready
    }

    /// Handles the next event, waiting for it at most until `until` and never longer than half a second, so that limits are checked.
    private func next(_ until: Int64) throws(XboxException) {
        guard let event = try clock.take(inbox, min(max(until - clock.now(), 1), 500)) else { return }
        switch event {
        case .link(let link): try self.link(link)
        case .localCandidate(let candidate):
            log.hide(candidate.address)
            local.append(candidate)
        case .localCandidatesComplete: localComplete = true
        case .channelOpen(let label):
            log.line("channel open: \(label)")
            channels.opened(label)
        case .channelText(let label, let text): if channels.received(label, text) { listener.idle() }
        case .second(let second): try self.second(second)
        case .rumble(let rumble): self.rumble(rumble)
        case .inputRevived:
            channels.inputRevived()
            // The console starts over with the controllers, so nothing would end what they rumble
            for pad in 0..<XboxChannels.maxControllers { listener.rumble(XboxRumble(pad: pad)) }
        case .controllers(let mask): controllersNow(mask)
        case .wanted(let picture):
            channels.want(picture)
            quality.ask(picture)
            report.asked.append(picture)
        }
        report.channelsReady = channels.ready
    }

    private func controllersNow(_ mask: Int) {
        for index in 0..<XboxChannels.maxControllers { channels.controller(index, present: mask >> index & 1 == 1) }
        // A state that came before its controller was known
        lock.withLock {
            for (index, pad) in pads.enumerated() { if let pad, mask >> index & 1 == 1 { transport?.controller(index, pad) } }
        }
    }

    private func link(_ link: XboxLink) throws(XboxException) {
        log.line("connection: \(link.rawValue)")
        if report.links.last != link { report.links.append(link) }
        switch link {
        case .pathFound: pathFoundAt = pathFoundAt ?? clock.now()
        case .failed: throw XboxException(report.links.contains(.secured) ? .connectionLost : pathFoundAt != nil ? .notSecured : .noPath, "connection")
        case .disconnected, .closed: throw XboxException(.connectionLost, "connection")
        default: break
        }
    }

    private func rumble(_ rumble: XboxRumble) {
        if report.firstRumble == nil {
            report.firstRumble = rumble
            log.line("first rumble: \(rumble)")
        }
        listener.rumble(rumble)
    }

    private func second(_ second: XboxSecond) throws(XboxException) {
        report.add(second)
        channels.again()
        if channels.ready, let plain = quality.second(second.picture) {
            channels.askTier(plain.alias)
            report.asked.append(plain)
        }
        if second.keyframeRequestsTotal > keyframeRequests { channels.requestKeyframe() }
        keyframeRequests = second.keyframeRequestsTotal
        if second.number == 1 || second.number % 10 == 0 {
            log.line("second \(second.number): \(second.picture?.description ?? "no picture yet"), \(second.frames) pictures, "
                + "\(XboxReport.rounded(second.megabits)) of \(XboxReport.rounded(Double(second.bitsAsked) / 1e6)) Mbit, \(second.packetsLost) lost, "
                + "\(second.packetsLostTotal) since the start, \(second.nacksTotal) asked again, \(second.packetsLateTotal) came too late, "
                + "\(second.packetsTwiceTotal) twice, \(second.packetsRecoveredTotal) repaired, \(second.packetsSlowTotal) of them late, "
                + "\(second.waitsTotal) waits for a keyframe, rtt \(second.rttMs < 0 ? "unknown" : "\(second.rttMs) ms by \(second.rttSource)"), "
                + "input \(second.input.reports) + \(second.input.heartbeats) + \(second.input.times)")
        }
        try listener.second(second)
    }

    static let countGraceMs: Int64 = 10_000
    static let gatherLimitMs: Int64 = 2_000
    static let candidatesEveryMs: Int64 = 500
    /// How long the cloud is asked for more while it sent nothing but a placeholder (5.4).
    static let placeholderLimitMs: Int64 = 15_000
    static let pathLimitMs: Int64 = 30_000
    static let secureLimitMs: Int64 = 12_000
    /// Longer than the outages of a poor Wi-Fi that the stream survives (3.5 s was seen).
    static let silenceLimitMs: Int64 = 15_000
    /// For the start order of the channels; it takes less than a second.
    static let channelsLimitMs: Int64 = 20_000
}
#endif
