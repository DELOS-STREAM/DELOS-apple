import Darwin
import DelosCore

/// How this device reaches a PC, which decides the size of the video packets (`detectServerConnectionType` of DELOS for Android,
/// NvConnection.java:181-274). A tunnel takes smaller packets than the 1392 bytes of a local stream: they would be lost without a word, and a PC behind a
/// VPN often has a private address, which the streaming core takes for a local one (DELOS-apple#117). Android asks the system whether the active network
/// is a VPN; here the interface the packets leave through tells, as in Moonlight Qt (`NvComputer::getActiveAddressReachability`, GPL-3.0, whose
/// idea this is).
public enum HostRoute {
    /// The least MTU of a home network: some routers announce their PPPoE line's 1492 on it, which a packet of 1392 bytes with its headers (at most 1488)
    /// still fits. What carries less is a tunnel. The same value on Android and Linux.
    static let fullMTU = 1492
    /// Interfaces that are no network at the device: VPNs (utun, ipsec, ppp, tun, tap), ZeroTier's (feth, zt) and cellular (pdp_ip), which Android too
    /// always treats as remote.
    static let remoteNames = ["utun", "ipsec", "ppp", "tun", "tap", "feth", "zt", "pdp_ip"]
    /// NAT64's well-known prefix 64:ff9b::/96: an IPv4 PC behind a translator.
    static let nat64: [UInt8] = [0, 0x64, 0xFF, 0x9B] + [UInt8](repeating: 0, count: 8)

    /// Whether [interface] leads out of the local network, or through a tunnel.
    static func isRemote(_ interface: NetworkInterface) -> Bool {
        interface.pointToPoint || interface.mtu > 0 && interface.mtu < fullMTU || remoteNames.contains { interface.name.hasPrefix($0) }
    }

    /// The location of the PC at [host], reached from this device's address [local]: remote through a tunnel, local in the interface's own subnet, else the core decides from the address.
    static func location(host: [UInt8], local: [UInt8], interfaces: [NetworkInterface]) -> StreamingLocation {
        if host.starts(with: nat64) { return .remote }
        guard let interface = interfaces.first(where: { $0.addresses.contains { $0.bytes == local } }) else { return .automatic }
        if isRemote(interface) { return .remote }
        let near = interface.addresses.contains { $0.bytes == local && IPBytes.sameSubnet(own: $0.bytes, prefix: $0.prefix, target: host) }
        return near ? .local : .automatic
    }

    /// The location of the PC named [host] (an address or a name) as the routes are now. No packet is sent but a name's lookup.
    @concurrent public static func location(of host: String) async -> StreamingLocation {
        guard let interfaces = NetworkInterface.current(), let (target, local) = ends(host) else { return .automatic }
        let location = location(host: target, local: local, interfaces: interfaces)
        let interface = interfaces.first { $0.addresses.contains { $0.bytes == local } }
        DiagLog.i("HostRoute", "to the PC through \(interface?.name ?? "?"), MTU \(interface?.mtu ?? 0): \(location)")
        return location
    }

    /// The first address of [host] there is a route to, and this device's address on that route. Blocking (a name's lookup).
    private static func ends(_ host: String) -> (target: [UInt8], local: [UInt8])? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        var list: UnsafeMutablePointer<addrinfo>?
        // The port is never used: connecting a datagram socket only chooses the route
        guard getaddrinfo(host, "47998", &hints, &list) == 0 else { return nil }
        defer { freeaddrinfo(list) }
        var next = list
        while let i = next {
            defer { next = i.pointee.ai_next }
            guard let address = i.pointee.ai_addr, let target = IPBytes.of(address) else { continue }
            let fd = socket(i.pointee.ai_family, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            guard connect(fd, address, i.pointee.ai_addrlen) == 0 else { continue }
            var own = sockaddr_storage(), length = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let local = withUnsafeMutablePointer(to: &own) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) == 0 ? IPBytes.of($0) : nil }
            }
            if let local { return (target, local) }
        }
        return nil
    }
}
