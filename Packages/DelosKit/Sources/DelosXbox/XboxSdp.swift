#if DELOS_XBOX
import Foundation

/// One format of the video offer; `retransmission` is the payload type of its repeated packets (RFC 4588), when offered.
struct XboxVideoFormat: Sendable {
    let payload: Int
    let parameters: String
    var retransmission: Int?
}

/// What the offer asks for (6.1): one row per variant, so that a test on the console is a change of row, not of code.
enum XboxOfferProfile: String, Sendable {
    /// As a Chrome desktop offers H.264, Main profile first. The service was built for it.
    case browser = "BROWSER"
    /// One format that names the largest picture and rate: 1920 × 1080 (8160 macroblocks) at 60 pictures a second.
    case sized = "SIZED"

    var formats: [XboxVideoFormat] {
        switch self {
        case .browser: [
            XboxVideoFormat(payload: 127, parameters: "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=4d001f", retransmission: 125),
            XboxVideoFormat(payload: 106, parameters: "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f", retransmission: 107),
            XboxVideoFormat(payload: 102, parameters: "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42001f", retransmission: 103)]
        case .sized: [
            XboxVideoFormat(payload: 102, parameters: "level-asymmetry-allowed=0;packetization-mode=1;profile-level-id=42e01f;max-fs=8160;max-mbps=489600")]
        }
    }
}

/// What the transport library made for the connection and the offer needs: credentials, never logged.
struct XboxLocalPeer {
    let usernameFragment: String
    let password: String
    let fingerprint: String
    let sessionID: String
}

/// Writes our offer (6.1): three sections over one transport, DTLS client role.
enum XboxOffer {
    private static let opus = 111

    /// The audio section without the transport's lines, as the transport library takes a track.
    static func audioSection() -> String { lines(["m=audio 9 UDP/TLS/RTP/SAVPF \(opus)", "c=IN IP4 0.0.0.0"] + audio()) }

    static func videoSection(_ profile: XboxOfferProfile, _ bitsPerSecond: Int) -> String { lines(videoHead(profile, bitsPerSecond) + video(profile)) }

    static func build(_ profile: XboxOfferProfile, _ bitsPerSecond: Int, _ peer: XboxLocalPeer) -> String {
        let transport = ["a=rtcp:9 IN IP4 0.0.0.0", "a=ice-ufrag:\(peer.usernameFragment)", "a=ice-pwd:\(peer.password)", "a=ice-options:trickle",
                         "a=fingerprint:sha-256 \(peer.fingerprint)", "a=setup:active"]
        var all = ["v=0", "o=- \(peer.sessionID) 2 IN IP4 127.0.0.1", "s=-", "t=0 0", "a=group:BUNDLE 0 1 2", "a=msid-semantic: WMS"]
        all += ["m=audio 9 UDP/TLS/RTP/SAVPF \(opus)", "c=IN IP4 0.0.0.0"] + transport + audio()
        all += videoHead(profile, bitsPerSecond) + transport + video(profile)
        all += ["m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "c=IN IP4 0.0.0.0"] + transport.dropFirst()
        all += ["a=mid:2", "a=sctp-port:5000", "a=max-message-size:262144"]
        return lines(all)
    }

    private static func lines(_ all: [String]) -> String { all.map { $0 + "\r\n" }.joined() }

    private static func audio() -> [String] {
        ["a=mid:0", "a=recvonly", "a=rtcp-mux", "a=rtpmap:\(opus) opus/48000/2", "a=fmtp:\(opus) minptime=10;useinbandfec=1;stereo=1"]
    }

    private static func videoHead(_ profile: XboxOfferProfile, _ bitsPerSecond: Int) -> [String] {
        let payloads = profile.formats.flatMap { [$0.payload, $0.retransmission].compactMap(\.self) }
        // The bandwidth line belongs directly after c=
        return ["m=video 9 UDP/TLS/RTP/SAVPF \(payloads.map(String.init).joined(separator: " "))", "c=IN IP4 0.0.0.0", "b=AS:\(bitsPerSecond / 1000)"]
    }

    private static func video(_ profile: XboxOfferProfile) -> [String] {
        ["a=mid:1", "a=recvonly", "a=rtcp-mux", "a=rtcp-rsize"] + profile.formats.flatMap { f in
            ["a=rtpmap:\(f.payload) H264/90000", "a=rtcp-fb:\(f.payload) goog-remb", "a=rtcp-fb:\(f.payload) ccm fir", "a=rtcp-fb:\(f.payload) nack",
             "a=rtcp-fb:\(f.payload) nack pli", "a=fmtp:\(f.payload) \(f.parameters)"]
                + (f.retransmission.map { ["a=rtpmap:\($0) rtx/90000", "a=fmtp:\($0) apt=\(f.payload)"] } ?? [])
        }
    }
}

/// A session description, read as far as DELOS needs it.
struct XboxDescription {
    struct Media {
        let kind: String
        /// Refused by the other side: port 0.
        let refused: Bool
        let mid: String?
        /// Payload type and `codec/rate`, in the order of preference.
        let formats: [(payload: Int, codec: String)]
        let parameters: [Int: String]
        let sendsSources: Bool
        let direction: String

        init(_ lines: ArraySlice<String>) {
            func values(_ key: String) -> [Substring] { lines.filter { $0.hasPrefix("a=\(key):") }.map { $0.dropFirst(key.count + 3) } }
            /// `payload rest`
            func numbered(_ key: String) -> [Int: String] {
                Dictionary(values(key).compactMap { value in
                    let parts = value.split(separator: " ", maxSplits: 1)
                    return parts.count == 2 ? Int(parts[0]).map { ($0, String(parts[1])) } : nil
                }, uniquingKeysWith: { $1 })
            }
            let head = lines.first!.dropFirst(2).components(separatedBy: " ")
            kind = head[0]
            refused = head.count > 1 && head[1] == "0"
            mid = values("mid").first.map(String.init)
            let maps = numbered("rtpmap")
            formats = head.dropFirst(3).compactMap { Int($0) }.map { ($0, maps[$0] ?? "") }
            parameters = numbered("fmtp")
            sendsSources = lines.contains { $0.hasPrefix("a=ssrc:") }
            direction = ["sendrecv", "sendonly", "recvonly", "inactive"].first { lines.contains("a=\($0)") } ?? "sendrecv"
        }

        /// One line for the log: codecs and parameters, no credentials.
        func summary() -> String {
            let codecs = refused ? "refused" : formats.map { format in
                ["\(format.payload) \(format.codec)", parameters[format.payload]].compactMap(\.self).joined(separator: " ")
            }.joined(separator: ", ")
            return "\(kind): \(codecs) · \(direction)\(sendsSources ? "" : " · no SSRC")"
        }
    }

    private let lines: [String]
    let media: [Media]

    init(_ sdp: String) {
        // "\r\n" is one Character: split by scalars
        let lines = sdp.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let starts = lines.indices.filter { lines[$0].hasPrefix("m=") }
        media = zip(starts, starts.dropFirst() + [lines.count]).map { Media(lines[$0..<$1]) }
        self.lines = lines
    }

    private func attribute(_ key: String) -> String? { lines.first { $0.hasPrefix("a=\(key):") }.map { String($0.dropFirst(key.count + 3)) } }
    var usernameFragment: String? { attribute("ice-ufrag") }
    var password: String? { attribute("ice-pwd") }
    var fingerprint: String? { attribute("fingerprint") }
    var role: String? { attribute("setup") }
    var sessionID: String? {
        lines.first { $0.hasPrefix("o=") }.flatMap { line in
            let parts = line.split(separator: " ")
            return parts.count > 1 ? String(parts[1]) : nil
        }
    }

    /// The description for the log: only lines known to hold no credential, address or name; of the others the key alone.
    func redacted() -> [String] {
        var seen: Set<String> = []
        return lines.map { line in
            let key = String(line.prefix { $0 != ":" })
            return Self.safe.contains(key) || line.hasPrefix("m=") || line.hasPrefix("b=") ? line : "\(key.hasPrefix("a=") ? key : String(key.prefix(2))) \(XboxLog.removed)"
        }.filter { seen.insert($0).inserted }
    }

    /// Why this answer cannot be used, or nil when it can.
    func problem() -> String? {
        if usernameFragment == nil || password == nil { return "no_ice_credentials" }
        if fingerprint == nil { return "no_fingerprint" }
        // We offered the active side
        if role == "active" { return "wrong_dtls_role" }
        guard let video = media.first(where: { $0.kind == "video" }) else { return "no_video" }
        if video.refused || !video.formats.contains(where: { $0.codec.uppercased().hasPrefix("H264/") }) { return "video_refused" }
        return media.contains { $0.kind == "application" && !$0.refused } ? nil : "no_data_channels"
    }

    private static let safe: Set<String> = [
        "a=group", "a=mid", "a=setup", "a=rtpmap", "a=fmtp", "a=rtcp-fb", "a=rtcp-mux", "a=rtcp-rsize", "a=sendrecv", "a=sendonly", "a=recvonly", "a=inactive",
        "a=sctp-port", "a=max-message-size", "a=ice-lite", "a=ice-options", "a=extmap", "a=bundle-only", "s=-", "t=0 0", "v=0"]
}

/// The texts of the offer and answer exchange (5.3).
enum XboxExchange {
    static func offerBody(_ sdp: String) -> JsonObject {
        func versions(_ newest: Int) -> Json { ["minVersion": 1, "maxVersion": .number(newest)] }
        return ["messageType": "offer", "sdp": .text(sdp), "requestId": "1",
                "configuration": [
                    "chatConfiguration": ["bytesPerSample": 2, "expectedClipDurationMs": 20, "format": ["codec": "opus", "container": "webm"],
                                          "numChannels": 1, "sampleFrequencyHz": 24000],
                    "chat": versions(1), "control": versions(3), "input": versions(8), "message": versions(1)]]
    }

    /// The `exchangeResponse` text of an answer; nil when it is not there yet.
    static func response(_ body: String) -> String? {
        guard let text = parseObject(body)?.text("exchangeResponse"), text.contains(where: { !$0.isWhitespace }) else { return nil }
        return text
    }

    /// The negotiated channel versions in an SDP `exchangeResponse`, for the log.
    static func channelVersions(_ exchange: JsonObject) -> String {
        ["control", "input", "message", "chat"].map { name in
            let version = exchange.text(name) ?? exchange.child(name).flatMap { $0.text("version") ?? $0.text("maxVersion") }
            return "\(name) \(XboxLog.code(version) ?? "?")"
        }.joined(separator: ", ")
    }
}
#endif
