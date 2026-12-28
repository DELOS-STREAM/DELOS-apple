#if DELOS_XBOX
import Foundation

/// One ICE candidate as text ("candidate:…", without the "a=") and the media section it came with. Holds addresses: never logged whole.
struct XboxCandidate: Sendable {
    let text: String
    let mid: String
    let transport: String
    let priority: Int64
    let address: String
    let port: Int
    let type: String

    init(_ text: String, mid: String = "0") {
        (self.text, self.mid) = (text, mid)
        let body = text.hasPrefix("candidate:") ? text.dropFirst("candidate:".count) : text[...]
        let parts = body.split(whereSeparator: \.isWhitespace).map(String.init)
        func part(_ i: Int) -> String { i < parts.count ? parts[i] : "" }
        transport = part(2).lowercased()
        priority = Int64(part(3)) ?? 0
        address = part(4)
        port = Int(part(5)) ?? 0
        type = part(6) == "typ" ? part(7) : ""
    }

    var valid: Bool { text.hasPrefix("candidate:") && !address.isEmpty && (1...65535).contains(port) && !type.isEmpty }

    /// The cloud's first candidate may be one that carries no media (5.4, step 3): then another one follows.
    var placeholder: Bool { priority <= 1000 && XboxAddress.ipv4(address).map { $0[0] == 13 && (104...107).contains($0[1]) } == true }

    /// What may be logged: the type and the kind of address, without the address.
    var kind: String { "\(XboxLog.code(type) ?? "unknown") \(transport == "tcp" ? "TCP " : "")\(XboxAddress.kind(address))" }
}

/// Reads IP addresses from text without ever asking a name server.
enum XboxAddress {
    /// The eight groups of an IPv6 address, or nil when `text` is none.
    static func groups(_ text: String) -> [Int]? {
        let bare = text.prefix { $0 != "%" }.lowercased()
        guard bare.contains(":") else { return nil }
        let halves = bare.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        // An IPv4 address may only be the end of the whole
        func read(_ half: String, last: Bool) -> [Int]? {
            if half.isEmpty { return [] }
            let parts = half.components(separatedBy: ":")
            var result: [Int] = []
            for (i, group) in parts.enumerated() {
                if last, i == parts.count - 1, group.contains("."), let v4 = ipv4(group) {
                    result += [v4[0] << 8 | v4[1], v4[2] << 8 | v4[3]]
                } else if (1...4).contains(group.count), group.allSatisfy({ $0.isASCII && $0.isHexDigit }), let value = Int(group, radix: 16) {
                    result.append(value)
                } else {
                    return nil
                }
            }
            return result
        }
        guard let head = read(halves[0], last: halves.count == 1) else { return nil }
        if halves.count == 1 { return head.count == 8 ? head : nil }
        guard let tail = read(halves[1], last: true) else { return nil }
        let gap = 8 - head.count - tail.count
        return gap < 1 ? nil : head + Array(repeating: 0, count: gap) + tail
    }

    static func ipv4(_ text: String) -> [Int]? {
        let parts = text.components(separatedBy: ".")
        guard parts.count == 4 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard (1...3).contains(part.count), part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part), value <= 255 else { return nil }
            return value
        }
        return numbers.count == 4 ? numbers : nil
    }

    /// The IPv4 address and UDP port inside a Teredo address (2001:0::/32, RFC 4380 section 4); nil for any other address.
    static func teredo(_ text: String) -> (address: String, port: Int)? {
        guard let g = groups(text), g[0] == 0x2001, g[1] == 0 else { return nil }
        let high = g[6] ^ 0xFFFF, low = g[7] ^ 0xFFFF
        return ("\(high >> 8).\(high & 0xFF).\(low >> 8).\(low & 0xFF)", g[5] ^ 0xFFFF)
    }

    static func kind(_ text: String) -> String {
        if let v4 = ipv4(text) {
            return switch (v4[0], v4[1]) {
            case (10, _), (192, 168), (172, 16...31): "IPv4 local network"
            case (169, 254): "IPv4 link-local"
            case (127, _): "IPv4 loopback"
            case (100, 64...127): "IPv4 carrier network"
            default: "IPv4 internet"
            }
        }
        guard let g = groups(text) else { return "name" }
        if g[0] == 0x2001, g[1] == 0 { return "IPv6 Teredo" }
        if g[0] & 0xFFC0 == 0xFE80 { return "IPv6 link-local" }
        if g[0] & 0xFE00 == 0xFC00 { return "IPv6 local network" }
        return "IPv6 internet"
    }

    /// Whether `text` is an IPv6 address that reaches beyond this link.
    static func routedIPv6(_ text: String) -> Bool { groups(text).map { $0[0] & 0xFFC0 != 0xFE80 && $0.contains { $0 != 0 } } == true }
}

/// The exchange format of candidates and what DELOS does with the console's (5.4; XboxCandidates.kt).
enum XboxCandidates {
    static let end = "a=end-of-candidates"
    /// The port a console listens on besides the one it announces.
    private static let consolePort = 9002

    /// The console's candidates in an `exchangeResponse`, and whether they are all.
    struct Batch: Sendable {
        let candidates: [XboxCandidate]
        let complete: Bool
    }

    /// The body that carries our candidates: each entry is itself JSON text; the last one says that these are all.
    static func body(_ candidates: [XboxCandidate], _ usernameFragment: String) -> JsonObject {
        func entry(_ text: String, _ mid: String) -> Json {
            let entry: JsonObject = ["candidate": .text(text), "sdpMid": .text(mid), "sdpMLineIndex": .number(Int(mid) ?? 0), "usernameFragment": .text(usernameFragment)]
            return .text(entry.description)
        }
        return ["messageType": "iceCandidate", "candidate": .list(candidates.map { entry($0.text, $0.mid) } + [entry(end, candidates.first?.mid ?? "0")])]
    }

    /// Reads an `exchangeResponse` text; nil when it is not a list of candidates.
    static func read(_ exchange: String) -> Batch? {
        guard let entries = Json(parsing: exchange)?.list else { return nil }
        var complete = false
        let found = entries.compactMap { element -> XboxCandidate? in
            // Seen as objects; an entry that is JSON text, as we send them, is read as well
            guard let o = element.object ?? element.string.flatMap(parseObject) else { return nil }
            var text = (o.text("candidate") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("a=") { text.removeFirst(2) }
            if text.hasPrefix("end-of-candidates") { complete = true; return nil }
            let mid = o.text("sdpMid").flatMap { $0.isEmpty ? nil : $0 } ?? o.long("sdpMLineIndex").map { String($0) } ?? "0"
            let candidate = XboxCandidate(text, mid: mid)
            return candidate.valid ? candidate : nil
        }
        return Batch(candidates: found, complete: complete)
    }

    /// The candidates to try for the ones the console sent: TCP ones go; a Teredo address also gives the console's own IPv4 address on the port
    /// inside it and on ``consolePort``; the Teredo address itself stays only when this device has IPv6 (`ipv6`).
    static func expand(_ remote: [XboxCandidate], ipv6: Bool) -> [XboxCandidate] {
        var result: [XboxCandidate] = []
        var seen: Set<String> = []
        func add(_ c: XboxCandidate) { if seen.insert("\(c.address) \(c.port)").inserted { result.append(c) } }
        for c in remote {
            if c.transport != "udp" || c.text.contains(" tcptype ") { continue }
            guard let inner = XboxAddress.teredo(c.address) else { add(c); continue }
            if ipv6 { add(c) }
            if inner.port != 0 { add(host("teredo1", inner.address, inner.port, c.priority, c.mid)) }
            add(host("teredo2", inner.address, consolePort, c.priority - 1, c.mid))
        }
        return result
    }

    /// Host candidates from the session's configuration (5.4, step 4): the console's own addresses.
    static func fromConfiguration(_ serverDetails: JsonObject) -> [XboxCandidate] {
        var result: [XboxCandidate] = []
        func port(_ key: String) -> Int? { serverDetails.long(key).flatMap { (1...65535).contains($0) ? Int($0) : nil } }
        if let address = serverDetails.text("ipV4Address"), XboxAddress.ipv4(address) != nil {
            if let port = port("ipV4Port") { result.append(host("config1", address, port, configuredPriority, "0")) }
            result.append(host("config2", address, consolePort, configuredPriority - 1, "0"))
        }
        if let address = serverDetails.text("ipV6Address"), XboxAddress.groups(address) != nil, let port = port("ipV6Port") {
            result.append(host("config3", address, port, configuredPriority - 2, "0"))
        }
        return result
    }

    private static let configuredPriority: Int64 = 2_113_929_216

    private static func host(_ foundation: String, _ address: String, _ port: Int, _ priority: Int64, _ mid: String) -> XboxCandidate {
        XboxCandidate("candidate:\(foundation) 1 UDP \(min(max(priority, 1), Int64(Int32.max))) \(address) \(port) typ host", mid: mid)
    }
}
#endif
