import Darwin

/// The bytes of IP addresses and what two of them share.
public enum IPBytes {
    /// The bytes of a numeric IPv4 or IPv6 address; nil for a name.
    public static func parse(_ address: String) -> [UInt8]? {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 { return withUnsafeBytes(of: v4) { Array($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, address, &v6) == 1 { return withUnsafeBytes(of: v6) { Array($0) } }
        return nil
    }

    /// The bytes of a socket address; nil for another family than IPv4 and IPv6.
    public static func of(_ address: UnsafePointer<sockaddr>) -> [UInt8]? {
        switch Int32(address.pointee.sa_family) {
        case AF_INET: address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin_addr) { Array($0) } }
        case AF_INET6: address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) } }
        default: nil
        }
    }

    /// Whether [target] is in the subnet of [own] with [prefix] bits (same address family only).
    public static func sameSubnet(own: [UInt8], prefix: Int, target: [UInt8]) -> Bool {
        guard own.count == target.count, (1...(own.count * 8)).contains(prefix) else { return false }
        return (0..<prefix).allSatisfy { i in (own[i / 8] >> (7 - i % 8)) & 1 == (target[i / 8] >> (7 - i % 8)) & 1 }
    }
}

/// A network interface of this device that is up.
public struct NetworkInterface: Sendable, Equatable {
    public struct Address: Sendable, Equatable {
        public var bytes: [UInt8]
        /// The length of its subnet's prefix in bits.
        public var prefix: Int

        public init(bytes: [UInt8], prefix: Int) { (self.bytes, self.prefix) = (bytes, prefix) }
    }

    public var name: String
    /// The largest packet it carries in bytes; 0 when unknown.
    public var mtu: Int
    public var pointToPoint: Bool
    public var addresses: [Address]

    public init(name: String, mtu: Int, pointToPoint: Bool = false, addresses: [Address]) {
        (self.name, self.mtu, self.pointToPoint, self.addresses) = (name, mtu, pointToPoint, addresses)
    }

    /// Every interface that is up but the loopback; nil when the system does not tell.
    public static func current() -> [NetworkInterface]? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [String: NetworkInterface] = [:], order: [String] = []
        var next: UnsafeMutablePointer<ifaddrs>? = first
        while let i = next {
            defer { next = i.pointee.ifa_next }
            let flags = Int32(bitPattern: i.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = i.pointee.ifa_addr else { continue }
            let name = String(cString: i.pointee.ifa_name)
            if found[name] == nil {
                found[name] = NetworkInterface(name: name, mtu: 0, pointToPoint: flags & IFF_POINTOPOINT != 0, addresses: [])
                order.append(name)
            }
            if Int32(address.pointee.sa_family) == AF_LINK {
                if let data = i.pointee.ifa_data { found[name]?.mtu = Int(data.assumingMemoryBound(to: if_data.self).pointee.ifi_mtu) }
            } else if let own = IPBytes.of(address), let mask = i.pointee.ifa_netmask {
                // The system may leave out a mask's family and its last zeros: only its length tells what is there
                let start = own.count == 4 ? MemoryLayout<sockaddr_in>.offset(of: \.sin_addr)! : MemoryLayout<sockaddr_in6>.offset(of: \.sin6_addr)!
                let end = min(Int(mask.pointee.sa_len), start + own.count), raw = UnsafeRawPointer(mask)
                let bits = (start..<max(end, start)).reduce(0) { $0 + raw.load(fromByteOffset: $1, as: UInt8.self).nonzeroBitCount }
                found[name]?.addresses.append(Address(bytes: own, prefix: bits))
            }
        }
        return order.compactMap { found[$0] }
    }
}
