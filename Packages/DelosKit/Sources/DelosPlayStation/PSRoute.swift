import Darwin
import DelosCore
import Foundation

/// How a session reaches the console (PsRoutes of DELOS for Android): on the local network, or over the internet through
/// PSN (Remote/, docs/research/ps-remote-play-internet.md of DELOS for Android).
public enum PSRoutes {
    /// A route a session may take: the console found by the search, its stored address, or internet play.
    public enum Kind: Sendable, Equatable { case found, stored, internet }

    /// The routes a session tries, in order, the next one only when the one before failed. A console [found] on this network
    /// takes the LAN. Else, when internet play is [allowed] (a start, or a reconnect that may go over the internet) and
    /// [available]: the stored address first while it is on a subnet of this device ([storedOnLink]: at home a missed search
    /// must not make the start depend on PSN), then the internet; off that subnet, the internet alone. Otherwise the stored
    /// address, as before internet play.
    public static func plan(found: Bool, storedOnLink: Bool, allowed: Bool, available: Bool) -> [Kind] {
        if found { return [.found] }
        if !allowed || !available { return [.stored] }
        return storedOnLink ? [.stored, .internet] : [.internet]
    }

    /// Whether an interface of this device that is up has [address]'s subnet; true when the interfaces cannot be read or
    /// [address] is not numeric.
    public static func onLink(_ address: String) -> Bool {
        guard let target = IPBytes.parse(address), let interfaces = NetworkInterface.current() else { return true }
        return interfaces.contains { $0.addresses.contains { IPBytes.sameSubnet(own: $0.bytes, prefix: $0.prefix, target: target) } }
    }

    /// This device's IPv4 address on the network it reaches the internet through, or nil without one; no packet is sent. A
    /// different answer means another network (a hotspot instead of home Wi-Fi). Blocking (a socket call).
    public static func localAddress() -> String? {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        guard let dns = PSEndpoint.numeric("8.8.8.8", 53) else { return nil }
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(UInt16(dns.port)).bigEndian
        _ = inet_pton(AF_INET, dns.address, &a.sin_addr)
        let connected = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { return nil }
        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0, local.sin_addr.s_addr != 0 else { return nil }
        var raw = local.sin_addr
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &raw, &text, socklen_t(INET_ADDRSTRLEN))
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// The console's session id as ctrl delivers it (PsSessionIdWait of DELOS for Android). Over the internet ([internet]) the
/// console answers ctrl with LOGIN and may send SESSION_ID only once the data hole exists (spec 9.11): a successful LOGIN can
/// shorten the first wait.
final class PSSessionIDWait: @unchecked Sendable {
    static let afterLoginMs = 2_000

    private let internet: Bool
    private let afterLoginMs: Int
    private let condition = NSCondition()
    private var id: String?
    private var loggedInAtNs: UInt64 = 0
    private var ended = false

    init(internet: Bool, afterLoginMs: Int = afterLoginMs) {
        self.internet = internet
        self.afterLoginMs = afterLoginMs
    }

    var sessionID: String? { condition.withLock { id } }

    /// Every ctrl message.
    func onMessage(type: UInt16, payload: [UInt8]) {
        if type == PSControlSession.sessionID {
            condition.withLock { id = PSControlSession.sessionID(payload: payload); condition.broadcast() }
        }
        if internet, type == PSControlSession.login, payload.first == 0 {
            condition.withLock { loggedInAtNs = DispatchTime.now().uptimeNanoseconds; condition.broadcast() }
        }
    }

    /// The ctrl channel ended or the start was left: every wait returns now with what it has.
    func end() { condition.withLock { ended = true; condition.broadcast() } }

    /// Waits up to [ms] for the id; with [shortenOnLogin], at most ``afterLoginMs`` after a successful LOGIN. Blocking.
    func wait(ms: Int, shortenOnLogin: Bool) -> String? {
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(ms) * 1_000_000
        return condition.withLock {
            while id == nil, !ended {
                var deadline = until
                if shortenOnLogin, loggedInAtNs != 0 { deadline = min(until, loggedInAtNs + UInt64(afterLoginMs) * 1_000_000) }
                let now = DispatchTime.now().uptimeNanoseconds
                if now >= deadline { break }
                condition.wait(until: Date().addingTimeInterval(Double(deadline - now) / 1e9))
            }
            return id
        }
    }

    /// A client-made session id (protocol 4.5 fallback): decimal monotonic seconds, then base64 of 48 random bytes.
    static func ownSessionID(random: [UInt8] = SecureRandom.bytes(48)) -> String {
        String(DispatchTime.now().uptimeNanoseconds / 1_000_000_000) + Data(random).base64EncodedString()
    }
}
