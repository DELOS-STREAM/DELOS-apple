#if DELOS_XBOX
import DelosHost
import Foundation
import Synchronization
import Testing
@testable import DelosXbox

/// Every suite of this target is nested in here by an extension: what this run of the app keeps for itself (``XboxLeftSessions``, ``XboxRegions``,
/// ``XboxQuality``) is shared, so no two may run at once.
@Suite(.serialized) enum XboxTests {}

/// Time that passes only when the code waits; what is planned at a time runs when it comes.
final class FakeClock: XboxClock, @unchecked Sendable {
    private struct Plan {
        let time: Int64
        let order: Int
        let action: @Sendable () -> Void
    }
    private final class Open: XboxCloseable, @unchecked Sendable {
        private let lock = NSLock()
        private var open = true
        var isOpen: Bool { lock.withLock { open } }
        func close() { lock.withLock { open = false } }
    }

    // Not held while a plan runs
    private let lock = NSLock()
    private var time: Int64 = 1_000_000
    private var order = 0
    private var plans: [Plan] = []
    private var slept: [Int64] = []
    var sleeps: [Int64] { lock.withLock { slept } }

    func now() -> Int64 { lock.withLock { time } }

    func after(_ ms: Int64, _ action: @escaping @Sendable () -> Void) {
        lock.withLock {
            plans.append(Plan(time: time + ms, order: order, action: action))
            order += 1
        }
    }

    func later(_ ms: Int64, _ action: @escaping @Sendable () -> Void) -> any XboxCloseable {
        let open = Open()
        after(ms) { if open.isOpen { action() } }
        return open
    }

    func every(_ ms: Int64, _ action: @escaping @Sendable () -> Void) -> any XboxCloseable {
        let open = Open()
        @Sendable func plan() { after(ms) { if open.isOpen { action(); plan() } } }
        plan()
        return open
    }

    private func step(_ until: Int64) -> Bool {
        let next = lock.withLock { () -> Plan? in
            guard let i = plans.indices.min(by: { (plans[$0].time, plans[$0].order) < (plans[$1].time, plans[$1].order) }), plans[i].time <= until else { return nil }
            time = max(time, plans[i].time)
            return plans.remove(at: i)
        }
        next?.action()
        return next != nil
    }

    private func arrive(_ at: Int64) { lock.withLock { time = max(time, at) } }

    func sleep(_ ms: Int64) throws(XboxException) {
        if XboxStop.isStopped { throw XboxException(.cancelled, "wait") }
        lock.withLock { slept.append(ms) }
        let until = now() + ms
        while step(until) {}
        arrive(until)
    }

    func take<T: Sendable>(_ queue: BlockingQueue<T>, _ ms: Int64) throws(XboxException) -> T? {
        let until = now() + ms
        while true {
            if XboxStop.isStopped { throw XboxException(.cancelled, "wait") }
            if let item = queue.poll() { return item }
            if !step(until) { arrive(until); return nil }
        }
    }
}

final class FakeStore: XboxStore {
    private struct Kept {
        var refreshToken: String?
        var pendingSession: String?
        var account: String?
        var server: String?
    }
    private let kept: Mutex<Kept>
    var refreshToken: String? { get { kept.withLock { $0.refreshToken } } set { kept.withLock { $0.refreshToken = newValue } } }
    var pendingSession: String? { get { kept.withLock { $0.pendingSession } } set { kept.withLock { $0.pendingSession = newValue } } }
    var account: String? { get { kept.withLock { $0.account } } set { kept.withLock { $0.account = newValue } } }
    var server: String? { get { kept.withLock { $0.server } } set { kept.withLock { $0.server = newValue } } }
    let installID = "0f0e0d0c-0b0a-4908-8706-050403020100"
    init(_ refreshToken: String? = nil, pendingSession: String? = nil) { kept = Mutex(Kept(refreshToken: refreshToken, pendingSession: pendingSession)) }
}

/// The Keychain; ``broken``: it cannot be opened now.
final class FakeSecrets: SecretStorage, @unchecked Sendable {
    struct Broken: Error {}
    var items: [String: Data] = [:]
    var broken = false
    func read(account: String) throws -> Data? { if broken { throw Broken() } else { items[account] } }
    func write(_ data: Data, account: String) throws { if broken { throw Broken() } else { items[account] = data } }
    func delete(account: String) throws { if broken { throw Broken() } else { items[account] = nil } }
}

/// The lines of one ``log``: what one part hides, no other may say.
final class Lines: Sendable {
    private final class Sink: Sendable {
        let lines = Mutex<[String]>([])
        func add(_ line: String) { lines.withLock { $0.append(line) } }
    }
    private let sink: Sink
    let log: XboxLog
    var all: [String] { sink.lines.withLock { $0 } }
    var text: String { all.joined(separator: "\n") }
    func add(_ line: String) { sink.add(line) }
    func forget() { sink.lines.withLock { $0 = [] } }

    init() {
        let lines = Sink()
        log = XboxLog { lines.add($0) }
        sink = lines
    }
}

/// Values that must never reach a log: each stands for one kind of secret.
enum Secrets {
    static let deviceCode = "device-code-secret"
    static let userCode = "ABCD-1234"
    static let access = "access-token-secret"
    static let refresh = "refresh-token-secret"
    static let refresh2 = "refresh-token-second"
    static let userToken = "user-token-secret"
    static let xsts = "xsts-token-secret"
    static let hash = "7766554433"
    static let gamertag = "GamerTagOfOwner"
    static let realName = "Quiet Owner"
    static let userID = "2533274800000001"
    static let gsToken = "gs-token-secret"
    static let transfer = "transfer-token-secret"
    static let consoleID = "F4001122334455AA"
    static let consoleName = "Living room box"
    static let session = "11112222-3333-4444-5555-666677778888"
    static let title = "SECRETGAME"
    static let product = "9PRODUCTID42"
    static let game = "Name of a game"
    static let ourFragment = "ourUfrag"
    static let ourPassword = "ourPasswordOfTheConnection"
    static let ourAddress = "192.168.7.21"
    static let itsFragment = "itsUfrag"
    static let itsPassword = "itsPasswordOfTheConnection"
    static let fingerprint = "AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99"
    static let itsTeredo = "2001:0:4136:e378:8000:63bf:3fff:fdd2"
    static let itsAddress = "192.0.2.45"
    static let picture = "http://images-eds.xboxlive.com/image?url=pictureOfTheOwner..&format=png&w=64&h=64"

    static let all = [
        realName, deviceCode, userCode, "ABCD1234", access, refresh, refresh2, userToken, xsts, hash, gamertag, userID, gsToken, transfer, title, product, game, consoleID,
        consoleName, session, ourFragment, ourPassword, ourAddress, itsFragment, itsPassword, fingerprint, itsTeredo, itsAddress, "pictureOfTheOwner"]

    /// The secrets that stand in `text`.
    static func found(in text: String) -> [String] { all.filter { text.range(of: $0, options: .caseInsensitive) != nil } }
}

/// The whole service, scripted: sign-in, token chain, one console and one session. ``states`` are answered in order, the last one again and again;
/// ``override`` replaces the answer of a step (by its name in the log), or throws for "no network".
final class FakeService: XboxHttp, @unchecked Sendable {
    typealias Override = @Sendable (_ request: XboxRequest, _ before: Int) throws(XboxNoAnswer) -> HttpsAnswer?

    private let clock: FakeClock
    private let lock = NSRecursiveLock()
    private var asked: [XboxRequest] = []
    var requests: [XboxRequest] { lock.withLock { asked } }
    var states = [state("Provisioning"), state("ReadyToConnect"), state("Provisioned")]
    var power = "On"
    var override: Override = { _, _ in nil }

    init(_ clock: FakeClock) { self.clock = clock }

    func steps() -> [String] { requests.map(\.description) }
    func count(_ step: String) -> Int { requests.count { $0.step == step } }
    func forget() { lock.withLock { asked = [] } }

    func send(_ request: XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer {
        let before = lock.withLock {
            defer { asked.append(request) }
            return count(request.step)
        }
        if let answer = try override(request, before) { return answer }
        return try usual(request, before)
    }

    private func usual(_ r: XboxRequest, _ before: Int) throws(XboxNoAnswer) -> HttpsAnswer {
        switch r.step {
        case "sign-in code": return Self.ok(["device_code": .text(Secrets.deviceCode), "user_code": .text(Secrets.userCode), "verification_uri": "https://microsoft.example/link",
                                             "expires_in": 900, "interval": 5])
        case "sign-in": return before == 0 ? Self.error(400, "authorization_pending") : Self.tokens(Secrets.refresh)
        case "token renewal": return Self.tokens(Secrets.refresh2)
        case "user token": return Self.ok(Self.live(Secrets.userToken))
        case "streaming token", "web token", "store token": return Self.ok(Self.live(Secrets.xsts))
        case "streaming login", "cloud login", "free cloud login":
            let offering = r.url.dropFirst("https://".count).prefix { $0 != "." }
            return Self.ok(["gsToken": .text(Secrets.gsToken + (offering == "xhome" ? "" : offering)), "market": "CZ", "durationInSeconds": 14_400, "offeringSettings": ["regions": [
                ["name": "Second", "baseUri": "https://second.xboxlive.com", "isDefault": false],
                ["name": "First", "baseUri": "https://first.xboxlive.com/", "isDefault": true, "networkTestHostname": "first.test.example"]]]])
        case "transfer token": return Self.ok(["access_token": .text(Secrets.transfer), "expires_in": 300])
        case "profile": return Self.profile()
        case "profile name": return Self.ownName(nil)
        case "console list": return Self.ok(["results": [["serverId": .text(Secrets.consoleID), "deviceName": .text(Secrets.consoleName), "consoleType": "XboxSeriesX",
                                                          "powerState": .text(power), "wirelessWarning": true]]])
        case "device list": return Self.ok(["result": []])
        case "session start":
            let path = "v5/sessions/\(r.url.contains("/cloud/") ? "cloud" : "home")/\(Secrets.session)"
            return HttpsAnswer(code: 202, body: (["sessionId": .text(Secrets.session), "sessionPath": .text(path), "state": "Provisioning"] as JsonObject).description)
        case "session state": return lock.withLock { states.count > 1 ? states.removeFirst() : states[0] }
        case "session connect": return HttpsAnswer(code: 202, body: "")
        case "candidates":
            if r.method == "POST" { return HttpsAnswer(code: 202, body: "") }
            if before < 2 { return HttpsAnswer(code: 204, body: "") }
            let list: Json = [
                ["candidate": .text("a=candidate:1 1 UDP 100 \(Secrets.itsTeredo) 9002 typ host"), "sdpMid": "0", "sdpMLineIndex": "0"],
                ["candidate": .text("a=candidate:2 1 TCP 90 \(Secrets.itsAddress) 9 typ host tcptype active"), "sdpMid": "0", "sdpMLineIndex": 0],
                ["candidate": "a=end-of-candidates", "sdpMid": "0", "sdpMLineIndex": 0]]
            return Self.ok(["exchangeResponse": .text(list.description)])
        case "offer": return HttpsAnswer(code: 202, body: "")
        case "answer":
            let exchange: JsonObject = ["sdp": .text(Self.answerSdp()), "sdpType": "answer", "control": 3, "input": 8, "message": 1, "chat": 1]
            return before == 0 ? HttpsAnswer(code: 204, body: "") : Self.ok(["exchangeResponse": .text(exchange.description)])
        case "active sessions": return Self.ok(["totalItems": 0, "results": []])
        case "waiting time": return Self.ok(["estimatedTotalWaitTimeInSeconds": 400, "estimatedAllocationTimeInSeconds": 300, "titleId": .text(Secrets.title)])
        case "session configuration": return HttpsAnswer(code: 404, body: "")
        case "keepalive": return Self.ok(["reason": "None"])
        case "session end": return HttpsAnswer(code: 202, body: "")
        default: throw XboxNoAnswer(reason: "no such step in the fake: \(r.step) at \(clock.now())")
        }
    }

    static func ok(_ o: JsonObject) -> HttpsAnswer { HttpsAnswer(code: 200, body: o.description) }

    static func error(_ status: Int, _ code: String) -> HttpsAnswer {
        HttpsAnswer(code: status, body: (["error": .text(code), "error_description": .text("for \(Secrets.gamertag)")] as JsonObject).description)
    }

    /// The answer to the player's own name for himself.
    static func ownName(_ name: String?) -> HttpsAnswer {
        ok(["profileUsers": [["id": .text(Secrets.userID), "hostId": .text(Secrets.userID), "settings": .list(name.map { [["id": "RealName", "value": .text($0)]] } ?? [])]]])
    }

    /// A profile as the service answers it; `picture`: the address of the player's picture.
    static func profile(picture: String = Secrets.picture, score: String = "48250", name: String? = Secrets.realName) -> HttpsAnswer {
        let settings: [Json] = [["id": "GameDisplayPicRaw", "value": .text(picture)], ["id": "Gamerscore", "value": .text(score)], ["id": "Gamertag", "value": .text(Secrets.gamertag)]]
        return ok(["profileUsers": [["id": .text(Secrets.userID), "hostId": .text(Secrets.userID), "settings": .list(settings + (name.map { [["id": "GameDisplayName", "value": .text($0)]] } ?? [])),
            "isSponsoredUser": false]]])
    }

    static func state(_ name: String, code: String? = nil, message: String? = nil) -> HttpsAnswer {
        ok(["state": .text(name), "errorDetails": ["code": code.map(Json.text) ?? .null, "message": message.map(Json.text) ?? .null]])
    }

    static func tokens(_ refresh: String) -> HttpsAnswer { ok(["access_token": .text(Secrets.access), "refresh_token": .text(refresh), "expires_in": 3600]) }

    private static func live(_ token: String) -> JsonObject {
        ["Token": .text(token), "NotAfter": "2027-01-01T00:00:00Z",
         "DisplayClaims": ["xui": [["uhs": .text(Secrets.hash), "gtg": .text(Secrets.gamertag), "xid": .text(Secrets.userID)]]]]
    }

    /// An answer as a peer gives it: transport credentials, one H.264 format with retransmission, Opus without an SSRC, data channels.
    static func answerSdp(role: String = "passive", video: String = "m=video 9 UDP/TLS/RTP/SAVPF 127 125") -> String {
        [
            "v=0", "o=- 4611731400430051336 2 IN IP4 127.0.0.1", "s=-", "t=0 0", "a=group:BUNDLE 0 1 2",
            "m=audio 9 UDP/TLS/RTP/SAVPF 111", "c=IN IP4 \(Secrets.itsAddress)", "a=ice-ufrag:\(Secrets.itsFragment)", "a=ice-pwd:\(Secrets.itsPassword)",
            "a=fingerprint:sha-256 \(Secrets.fingerprint)", "a=setup:\(role)", "a=mid:0", "a=sendonly", "a=rtcp-mux", "a=rtpmap:111 opus/48000/2",
            video, "c=IN IP4 0.0.0.0", "a=setup:\(role)", "a=mid:1", "a=sendonly", "a=rtcp-mux", "a=rtpmap:127 H264/90000",
            "a=fmtp:127 packetization-mode=1;profile-level-id=4d001f", "a=rtpmap:125 rtx/90000", "a=fmtp:125 apt=127", "a=ssrc:42 cname:\(Secrets.gamertag)",
            "m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "c=IN IP4 0.0.0.0", "a=setup:\(role)", "a=mid:2", "a=sctp-port:5000",
        ].map { $0 + "\r\n" }.joined()
    }
}

/// A transport that connects when the first candidate comes and then reports ``secondsToSend`` seconds of video.
final class FakeTransport: XboxTransport, @unchecked Sendable {
    private let clock: FakeClock
    let request: XboxTransportRequest
    let media: (any XboxMedia)?
    private let events: @Sendable (XboxEvent) -> Void

    private(set) var texts: [(label: String, text: String)] = []
    /// What was asked of the input, in order with ``texts``: "start", "+0", "-0".
    private(set) var input: [String] = []
    private(set) var pads: [(index: Int, pad: XboxPad)] = []
    /// How many of ``texts`` had been sent when the input started.
    private(set) var textsBeforeInput = -1
    private(set) var candidates: [XboxCandidate] = []
    var secondsToSend = 180
    /// The lines of the pictures of a second.
    var lines: @Sendable (Int) -> Int = { _ in 1080 }
    /// The seconds in which nothing comes.
    var silent = 0..<0
    private(set) var closed = false
    var onCandidate: @Sendable (FakeTransport) -> Void = { $0.connect() }

    init(_ clock: FakeClock, _ request: XboxTransportRequest, _ media: (any XboxMedia)?, _ events: @escaping @Sendable (XboxEvent) -> Void) {
        (self.clock, self.request, self.media, self.events) = (clock, request, media, events)
    }

    func offer() -> String? {
        events(.localCandidate(XboxCandidate("candidate:1 1 UDP 2122317823 \(Secrets.ourAddress) 50000 typ host")))
        clock.after(50) { [events] in events(.localCandidatesComplete) }
        return "v=0\r\no=rtc 987654321 0 IN IP4 127.0.0.1\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=ice-ufrag:\(Secrets.ourFragment)\r\n"
            + "a=ice-pwd:\(Secrets.ourPassword)\r\na=fingerprint:sha-256 \(Secrets.fingerprint)\r\n"
    }

    func link(_ link: XboxLink) { events(.link(link)) }

    func connect() {
        link(.checking)
        clock.after(100) { [self] in link(.pathFound) }
        clock.after(200) { [self] in link(.secured) }
        clock.after(250) { [self] in
            link(.connected)
            for label in ["input", "message", "control", "chat"] { events(.channelOpen(label)) }
        }
        for n in stride(from: 1, through: secondsToSend, by: 1) {
            clock.after(200 + Int64(n) * 1000) { [self] in events(.second(Self.second(silent.contains(n) ? silent.lowerBound - 1 : n, lines(n)))) }
        }
    }

    func rumble(_ rumble: XboxRumble) { events(.rumble(rumble)) }
    func revive() { events(.inputRevived) }
    func receive(_ text: String) { events(.channelText(label: "message", text: text)) }

    func setAnswer(_ sdp: String) -> Bool { true }

    func addCandidate(_ candidate: XboxCandidate) -> Bool {
        candidates.append(candidate)
        if candidates.count == 1 { onCandidate(self) }
        return true
    }

    func selectedPath() -> (ours: XboxCandidate, theirs: XboxCandidate)? {
        (XboxCandidate("candidate:1 1 UDP 1 \(Secrets.ourAddress) 50000 typ host"), XboxCandidate("candidate:2 1 UDP 1 \(Secrets.itsAddress) 40000 typ host"))
    }

    /// Whether the handshake is answered.
    var acknowledges = true
    /// So many sends of the authorization fail.
    var refusals = 0

    func sendText(_ label: String, _ text: String) -> Bool {
        if text.contains("authorizationRequest"), refusals > 0 { refusals -= 1; return false }
        texts.append((label, text))
        if acknowledges, text.contains("\"Handshake\"") { clock.after(10) { [self] in receive(#"{"type":"HandshakeAck","id":"x"}"#) } }
        return true
    }

    func startInput() -> Bool {
        input.append("start")
        textsBeforeInput = texts.count
        return true
    }

    func setController(_ index: Int, present: Bool) { input.append((present ? "+" : "-") + "\(index)") }
    func controller(_ index: Int, _ pad: XboxPad) { pads.append((index, pad)) }

    private(set) var decodeTimes: [Int] = []
    private(set) var awake = 0
    func decodeTime(_ ms: Int) { decodeTimes.append(ms) }
    func keepAwake() { awake += 1 }

    /// The thread that brings the pictures, when it is not the clock's.
    var pictures: XboxThread?
    func close() {
        pictures?.join()
        closed = true
    }

    /// Second `n` of a steady 1080p stream: 60 pictures and 2,500,000 bytes.
    static func second(_ n: Int, _ lines: Int = 1080) -> XboxSecond {
        let size = XboxPicture(width: lines * 16 / 9, height: lines)
        return XboxSecond(number: n, frames: 60, videoBytes: 2_500_000, audioPackets: 50, audioPacketsTotal: n * 50, keyframeRequestsTotal: 1, packetsTotal: n * 2000,
                          bytesTotal: n * 2_500_000, framesTotal: n * 60, keyframesTotal: 1, firstPicture: size, picture: size, profile: 77, level: 42,
                          input: XboxInputCounts(metadata: 1, reports: n * 3, heartbeats: n * 4, times: n), rttMs: 5, bitsAsked: 20_000_000, picturesTotal: n * 60,
                          rttSource: .report, behindTotal: n / 20, queueMost: 2, submitMostMs: 3, gapMostMs: 17)
    }
}
#endif
