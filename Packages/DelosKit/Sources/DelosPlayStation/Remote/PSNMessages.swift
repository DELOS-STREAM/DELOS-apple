import Foundation

/// JSON written in a fixed member order, as Gson's JsonObject keeps it on DELOS for Android (PSN reads `initialParams` as
/// text, and Sony's own client writes it in this order).
indirect enum PSJSON: Sendable, Equatable {
    case string(String)
    case int(Int)
    /// A number written exactly as these digits (an account id past what a double holds).
    case number(String)
    case object([(String, PSJSON)])
    case array([PSJSON])

    static func == (a: PSJSON, b: PSJSON) -> Bool { a.text == b.text }

    var text: String {
        switch self {
        case .string(let s): Self.quote(s)
        case .int(let i): String(i)
        case .number(let digits): digits
        case .object(let members): "{" + members.map { Self.quote($0.0) + ":" + $0.1.text }.joined(separator: ",") + "}"
        case .array(let items): "[" + items.map(\.text).joined(separator: ",") + "]"
        }
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }

    /// Parses JSON text into Foundation values (objects as dictionaries); nil when it is not JSON.
    static func parse(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    /// The text of a JSON string or number value.
    static func string(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
        return nil
    }

    /// The integer of a JSON number (or numeric string, as Gson's `asInt` reads it).
    static func int(_ value: Any?) -> Int? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }
}

/// A hole punch candidate (9.6, 9.7).
struct PSCandidate: Sendable, Equatable {
    enum Kind: String, Sendable { case STATIC, LOCAL, STUN, DERIVED }

    let type: Kind
    let addr: String
    let port: Int
    var mappedAddr = "0.0.0.0"
    var mappedPort = 0

    var json: PSJSON {
        .object([("type", .string(type.rawValue)), ("addr", .string(addr)), ("mappedAddr", .string(mappedAddr)),
                 ("port", .int(port)), ("mappedPort", .int(mappedPort))])
    }

    static func of(_ o: [String: Any]) -> PSCandidate? {
        guard let type = (o["type"] as? String).flatMap(Kind.init(rawValue:)), let addr = PSJSON.string(o["addr"]),
              let port = PSJSON.int(o["port"]) else { return nil }
        return PSCandidate(type: type, addr: addr, port: port, mappedAddr: PSJSON.string(o["mappedAddr"]) ?? "0.0.0.0",
                           mappedPort: PSJSON.int(o["mappedPort"]) ?? 0)
    }
}

/// A signalling message (9.6): OFFER, RESULT, ACCEPT or TERMINATE, as the console sent it or as we send it.
struct PSNSessionMessage: Sendable, Equatable {
    static let offer = "OFFER"
    static let result = "RESULT"
    static let accept = "ACCEPT"
    static let terminate = "TERMINATE"
    private static let zeroSkey = Data(count: 16).base64EncodedString()

    let action: String
    let reqID: Int
    var error = 0
    var sid = 0
    var peerSid = 0
    var natType = 0
    var candidates: [PSCandidate] = []
    /// base64 of 20 bytes in an OFFER; empty in ACCEPT.
    var localHashedID = ""
    var accountID = ""

    var hashedID: [UInt8]? {
        guard let data = Data(base64Encoded: localHashedID), data.count == 20 else { return nil }
        return Array(data)
    }

    /// The message JSON (the text after `body=`).
    var json: String {
        let request: PSJSON = action == Self.result || action == Self.terminate ? .object([]) : .object([
            ("sid", .int(sid)), ("peerSid", .int(peerSid)), ("skey", .string(Self.zeroSkey)), ("natType", .int(natType)),
            ("candidate", .array(candidates.map(\.json))), ("defaultRouteMacAddr", .string("")),
            ("localPeerAddr", .object([("accountId", .string(accountID)), ("platform", .string("REMOTE_PLAY"))])),
            ("localHashedId", .string(localHashedID)),
        ])
        return PSJSON.object([("action", .string(action)), ("reqId", .int(reqID)), ("error", .int(error)), ("connRequest", request)]).text
    }

    /// The payload string of a session message: `ver=1.0, type=text, body=<json>`.
    static func payload(_ message: PSNSessionMessage) -> String { "ver=1.0, type=text, body=" + message.json }

    /// Reads a payload the console sent; nil when it is not a message. Sony's `"localPeerAddr":` without a value is repaired
    /// (9.6, Receiving).
    static func parse(_ payload: String) -> PSNSessionMessage? {
        guard let at = payload.range(of: "body=") else { return nil }
        guard let o = PSJSON.parse(repair(String(payload[at.upperBound...]))) as? [String: Any],
              let action = o["action"] as? String else { return nil }
        let request = o["connRequest"] as? [String: Any]
        func int(_ name: String) -> Int { PSJSON.int(request?[name]) ?? 0 }
        let candidates = (request?["candidate"] as? [Any])?.compactMap { ($0 as? [String: Any]).flatMap(PSCandidate.of) } ?? []
        return PSNSessionMessage(action: action, reqID: PSJSON.int(o["reqId"]) ?? 0, error: PSJSON.int(o["error"]) ?? 0,
                                 sid: int("sid"), peerSid: int("peerSid"), natType: int("natType"), candidates: candidates,
                                 localHashedID: request?["localHashedId"] as? String ?? "")
    }

    /// Inserts `{}` after `"localPeerAddr":` when no object follows.
    static func repair(_ json: String) -> String {
        let key = Array("\"localPeerAddr\":".utf8)
        let bytes = Array(json.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 8)
        var i = 0
        while i < bytes.count {
            if bytes[i] == key[0], i + key.count <= bytes.count, Array(bytes[i..<(i + key.count)]) == key {
                out += key
                i += key.count
                var j = i
                while j < bytes.count, bytes[j] == 0x20 { j += 1 }
                if j >= bytes.count || bytes[j] != UInt8(ascii: "{") { out += Array("{}".utf8) }
                continue
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}
