import Darwin
import DelosCore
import Foundation

/// STUN Binding (RFC 5389) from a hole's own socket, and the NAT's port allocation (9.7 steps 2 and 3; PsStun of DELOS for
/// Android).
enum PSStun {
    private static let magic: UInt32 = 0x2112_A442
    private static let bindingRequest: UInt16 = 0x0001
    private static let bindingResponse: UInt16 = 0x0101
    private static let mappedAddress: UInt16 = 0x0001
    private static let xorMappedAddress: UInt16 = 0x0020

    /// Public servers only: Google's and Cloudflare's (DELOS does not send its players' addresses to another project's
    /// server). Every server is asked at once, so the order does not matter.
    static let servers: [(host: String, port: Int)] = [
        ("stun.l.google.com", 19302), ("stun.cloudflare.com", 3478), ("stun1.l.google.com", 19302), ("stun2.l.google.com", 19302),
        ("stun3.l.google.com", 19302), ("stun4.l.google.com", 19302),
    ]

    /// How long the answers are awaited in total: a network that blocks UDP fails after this, not after one wait per server.
    static let totalMs = 2000
    /// Servers asked for the port step: enough distinct ones to see a constant step.
    private static let allocationServers = 4
    /// Servers asked when only the mapped address is needed (the first answer counts).
    private static let addressServers = 3

    static func request(_ transaction: [UInt8]) -> [UInt8] {
        [0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42] + transaction
    }

    private static func u16(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) << 8 | Int(b[at + 1]) }
    private static func u32(_ b: [UInt8], _ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 << 8 | UInt32(b[at + $1]) } }

    /// The mapped IPv4 address of a Binding success response for [transaction], or nil.
    static func parse(_ packet: [UInt8], transaction: [UInt8]) -> PSEndpoint? {
        guard packet.count >= 20, u16(packet, 0) == Int(bindingResponse), u32(packet, 4) == magic,
              Array(packet[8..<20]) == transaction else { return nil }
        let size = u16(packet, 2)
        guard 20 + size <= packet.count else { return nil }
        var mapped: PSEndpoint?
        var at = 20
        while packet.count - at >= 4 {
            let type = u16(packet, at)
            let length = u16(packet, at + 2)
            at += 4
            if length > packet.count - at { break }
            let value = Array(packet[at..<(at + length)])
            at += length
            at += min((4 - length % 4) % 4, packet.count - at)
            guard length >= 8, value[1] == 0x01 else { continue } // IPv4 only
            let port = u16(value, 2)
            let ip = Array(value[4..<8])
            switch UInt16(type) {
            case xorMappedAddress:
                let cookie: [UInt8] = [0x21, 0x12, 0xA4, 0x42]
                let x = (0..<4).map { ip[$0] ^ cookie[$0] }
                return PSEndpoint(address: x.map(String.init).joined(separator: "."), port: port ^ Int(magic >> 16))
            case mappedAddress:
                if mapped == nil { mapped = PSEndpoint(address: ip.map(String.init).joined(separator: "."), port: port) }
            default: break
            }
        }
        return mapped
    }

    /// Resolves the servers (IPv4 only), skipping those that do not resolve, and keeps one per address: names of one operator
    /// may resolve to the same host, and a NAT maps one destination the same way even when it is symmetric.
    static func resolve(_ servers: [(host: String, port: Int)] = servers) -> [PSEndpoint] {
        var seen = Set<String>()
        return servers.compactMap { server -> PSEndpoint? in
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_DGRAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(server.host, nil, &hints, &result) == 0, let result else { return nil }
            defer { freeaddrinfo(result) }
            guard let address = result.pointee.ai_addr else { return nil }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { a -> String in
                var raw = a.pointee.sin_addr
                var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &raw, &text, socklen_t(INET_ADDRSTRLEN))
                return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            guard seen.insert(ip).inserted else { return nil }
            return PSEndpoint(address: ip, port: server.port)
        }
    }

    /// The port step of the NAT from the mapped [ports] of distinct servers seen from one socket, asked in the order of
    /// [order] (9.7 step 3; a server that did not answer leaves a gap): 0 when they are equal (endpoint-independent), the
    /// step when it is constant, nil when the steps differ (random allocation, not handled).
    static func increment(_ ports: [Int], order: [Int]? = nil) -> Int? {
        let order = order ?? Array(ports.indices)
        if ports.count < 2 || ports.allSatisfy({ $0 == ports[0] }) { return 0 }
        let span = order[1] - order[0]
        let step = (ports[1] - ports[0]) / span
        return ports.indices.allSatisfy { ports[$0] - ports[0] == step * (order[$0] - order[0]) } ? step : nil
    }

    /// Asks [servers] at once from [socket] (unconnected) and waits up to [timeoutMs] in total: the mapped address of the
    /// last server asked that answered, and with [allocation] the NAT's port step across up to ``allocationServers`` of them
    /// (0 without [allocation]). Nil when none answered: the network blocks UDP, or the device has no IPv4 route.
    static func discover(_ socket: PSDatagramSocket, servers: [PSEndpoint], allocation: Bool,
                         timeoutMs: Int = totalMs) -> (mapped: PSEndpoint, increment: Int?)? {
        let asked = Array(servers.prefix(allocation ? allocationServers : addressServers))
        let transactions = asked.map { _ in SecureRandom.bytes(12) }
        for (i, server) in asked.enumerated() {
            do { try socket.send(request(transactions[i]), to: server) } catch { DiagLog.i("PsStun", "STUN: \(error)") }
        }
        var answers: [Int: PSEndpoint] = [:]
        let wanted = allocation ? asked.count : 1
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
        do {
            while answers.count < wanted {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < until, let p = try socket.receive(timeoutMs: Int((until - now) / 1_000_000) + 1) else { break }
                for i in asked.indices where answers[i] == nil {
                    if let a = parse(p.bytes, transaction: transactions[i]) { answers[i] = a }
                }
            }
        } catch { DiagLog.i("PsStun", "STUN: \(error)") }
        guard let last = answers.keys.max() else {
            DiagLog.i("PsStun", "no STUN answer from \(asked.count) servers in \(timeoutMs) ms")
            return nil
        }
        let keys = answers.keys.sorted()
        let ports = keys.map { answers[$0]!.port }
        let step = allocation ? increment(ports, order: keys) : 0
        DiagLog.i("PsStun", "mapped ports \(ports), increment \(step.map(String.init) ?? "null")")
        return (answers[last]!, step)
    }
}
