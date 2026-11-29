import Darwin
import Foundation
import Network

/// A console that answered a search (2.2).
public struct PSHost: Sendable, Equatable {
    public let address: String
    public let ps5: Bool
    /// 200 on, 620 rest mode.
    public let status: Int
    public let hostID: String?
    public let name: String?
    public let systemVersion: String?
    public let protocolVersion: String?
    public let requestPort: Int
    public let runningApp: String?
    public var awake: Bool { status == 200 }
    public var standby: Bool { status == 620 }
    public var target: PSTarget { .fromDiscovery(protocolVersion: protocolVersion, systemVersion: systemVersion) }
}

public enum PSDiscoveryError: Error, Sendable, Equatable {
    /// iOS/tvOS require com.apple.developer.networking.multicast for broadcast discovery. Unicast remains available.
    case broadcastDenied
    case socket(operation: String, code: Int32)
    case invalidAddress
    case invalidCredential
}

/// Discovery and wake over UDP 987 (PS4) and 9302 (PS5), section 2. Text messages, LF lines, one trailing NUL.
/// Uses Network for unicast and an actor-owned, nonblocking BSD socket for broadcast; no multicast entitlement is assumed.
public actor PSDiscovery {
    public static let ps4Port: UInt16 = 987
    public static let ps5Port: UInt16 = 9302
    public static let ps4Protocol = "00020020"
    public static let ps5Protocol = "00030010"

    public init() {}

    public static func searchMessage(ps5: Bool) -> [UInt8] {
        Array("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:\(ps5 ? ps5Protocol : ps4Protocol)\n\0".utf8)
    }

    /// The wake message; registKey is the stored registration key (its ASCII hex text up to the first NUL).
    public static func wakeMessage(ps5: Bool, registKey: [UInt8]) throws -> [UInt8] {
        Array(("WAKEUP * HTTP/1.1\nclient-type:vr\nauth-type:R\nmodel:w\napp-type:r\nuser-credential:\(try credential(registKey))\n" +
            "device-discovery-protocol-version:\(ps5 ? ps5Protocol : ps4Protocol)\n\0").utf8)
    }

    /// The registration key text (≤ 8 hex characters up to the first NUL) read as a number and written in decimal (2.3).
    public static func credential(_ registKey: [UInt8]) throws -> String {
        let text = String(decoding: registKey.prefix { $0 != 0 }.prefix(8), as: UTF8.self)
        guard let value = Int64(text, radix: 16) else { throw PSDiscoveryError.invalidCredential }
        return String(value)
    }

    /// Reads an answer; nil when it is not a discovery answer.
    public static func parse(address: String, data: [UInt8], length: Int? = nil) -> PSHost? {
        let size = length ?? data.count
        guard (0...data.count).contains(size) else { return nil }
        let bytes = data.prefix(size).reversed().drop(while: { $0 == 0 }).reversed()
        let lines = PSHTTPResponse.latin1(bytes).components(separatedBy: "\n").map { line in
            line.hasSuffix("\r") ? String(line.dropLast()) : line
        }
        let first = Array((lines.first ?? "").utf8)
        guard first.count >= 12, first.starts(with: Array("HTTP/1.1 ".utf8)),
              first[9...11].allSatisfy({ (48...57).contains($0) }),
              let status = Int(String(decoding: first[9...11], as: UTF8.self)) else { return nil }
        let headers = PSHTTPResponse.fields(lines.dropFirst())
        let version = headers["device-discovery-protocol-version"]
        return PSHost(address: address, ps5: version == ps5Protocol || headers["host-type"]?.lowercased() == "ps5", status: status,
                      hostID: headers["host-id"], name: headers["host-name"], systemVersion: headers["system-version"],
                      protocolVersion: version, requestPort: headers["host-request-port"].flatMap(Int.init) ?? 9295,
                      runningApp: headers["running-app-name"])
    }

    /// Searches a stored/manual console address for both generations. Broadcast must be explicitly requested separately.
    public func search(target: String, timeout: Duration = .seconds(2), stopWhen: @escaping @Sendable (PSHost) -> Bool = { _ in false }) async throws -> [PSHost] {
        let seconds = PSNetworkConnection.seconds(timeout)
        guard seconds > 0 else { return [] }
        return try await withThrowingTaskGroup(of: [PSHost].self) { group in
            for ps5 in [true, false] {
                group.addTask { try await Self.searchUnicast(target: target, ps5: ps5, seconds: seconds, stopWhen: stopWhen) }
            }
            var found: [PSHost] = []
            while let hosts = try await group.next() {
                for host in hosts { Self.store(host, in: &found) }
                if hosts.contains(where: stopWhen) { group.cancelAll(); break }
            }
            return found
        }
    }

    /// Searches the limited or subnet-directed broadcast address. Permission denial is reported, never converted to an empty result.
    public func searchBroadcast(address: String = "255.255.255.255", timeout: Duration = .seconds(2),
                                stopWhen: @escaping @Sendable (PSHost) -> Bool = { _ in false }) async throws -> [PSHost] {
        try await Self.searchDatagrams(to: [address], broadcast: true, timeout: timeout, stopWhen: stopWhen)
    }

    /// Every console on the local network: the broadcast, and where the system refuses it (iOS and tvOS without the multicast
    /// entitlement answer a broadcast with "no route to host"), the search message sent to each address of the device's own
    /// IPv4 networks instead (Wi-Fi and Ethernet subnets of at most 1,022 addresses), which plain unicast allows.
    /// `broadcastDenied` only when there is no such network either.
    public func searchLocalNetwork(timeout: Duration = .seconds(2.5),
                                   stopWhen: @escaping @Sendable (PSHost) -> Bool = { _ in false }) async throws -> [PSHost] {
        do {
            return try await searchBroadcast(timeout: timeout, stopWhen: stopWhen)
        } catch PSDiscoveryError.broadcastDenied {
            let addresses = Self.localNetworks().flatMap { Self.hosts(address: $0.address, mask: $0.mask) }.map(Self.text)
            guard !addresses.isEmpty else { throw PSDiscoveryError.broadcastDenied }
            return try await Self.searchDatagrams(to: addresses, broadcast: false, timeout: timeout, stopWhen: stopWhen)
        }
    }

    /// The search messages to [destinations] (a broadcast address, or every host of a subnet) from one nonblocking socket,
    /// every 500 ms, and the answers that come back until [timeout].
    private static func searchDatagrams(to destinations: [String], broadcast: Bool, timeout: Duration,
                                        stopWhen: @escaping @Sendable (PSHost) -> Bool) async throws -> [PSHost] {
        let socket = try datagramSocket(broadcast: broadcast)
        defer { Darwin.close(socket) }
        let until = ContinuousClock.now.advanced(by: timeout)
        var nextSend = ContinuousClock.now
        var found: [PSHost] = []
        var buffer = [UInt8](repeating: 0, count: 2048)
        while ContinuousClock.now < until {
            try Task.checkCancellation()
            if ContinuousClock.now >= nextSend {
                for destination in destinations {
                    for ps5 in [true, false] {
                        do {
                            try send(socket: socket, address: destination, port: ps5 ? ps5Port : ps4Port, bytes: searchMessage(ps5: ps5),
                                     broadcast: broadcast)
                        } catch PSDiscoveryError.socket where !broadcast {
                            // One address of a sweep that cannot be reached (no ARP answer, a full send buffer) is skipped
                        }
                    }
                }
                nextSend = .now.advanced(by: .milliseconds(500))
            }
            var source = sockaddr_in()
            var sourceLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &source) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(socket, &buffer, buffer.count, 0, $0, &sourceLength) }
            }
            let code = errno
            if received >= 0 {
                let address = text(UInt32(bigEndian: source.sin_addr.s_addr))
                guard let host = parse(address: address, data: buffer, length: received) else { continue }
                store(host, in: &found)
                if stopWhen(host) { return found }
            } else if code == EAGAIN || code == EWOULDBLOCK {
                try await Task.sleep(for: .milliseconds(20))
            } else if code != EINTR, broadcast || ![ECONNREFUSED, EHOSTUNREACH, EHOSTDOWN, ENETUNREACH].contains(code) {
                // A sweep may hear an address it searched that is not there; only a broadcast's failure is the search's
                throw socketError("receive broadcast", code)
            }
        }
        return found
    }

    /// The IPv4 address and netmask (host byte order) of each Wi-Fi or Ethernet interface that is up.
    static func localNetworks() -> [(address: UInt32, mask: UInt32)] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var networks: [(address: UInt32, mask: UInt32)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            let name = String(cString: entry.pointee.ifa_name)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  name.hasPrefix("en") || name.hasPrefix("bridge"),
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  let netmask = entry.pointee.ifa_netmask else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            networks.append((ip, mask))
        }
        return networks
    }

    /// Every other host address of [address]'s subnet, without the network and broadcast addresses; none for a subnet larger
    /// than /22 (a sweep there would flood the network) or a /31 and /32.
    static func hosts(address: UInt32, mask: UInt32) -> [UInt32] {
        let prefix = mask.nonzeroBitCount
        guard (22...30).contains(prefix), mask.leadingZeroBitCount == 0, (~mask & (~mask + 1)) == 0 else { return [] }
        let network = address & mask, last = network | ~mask
        return ((network + 1)..<last).filter { $0 != address }
    }

    /// Dotted text of an IPv4 address in host byte order.
    static func text(_ address: UInt32) -> String {
        "\(address >> 24 & 0xff).\(address >> 16 & 0xff).\(address >> 8 & 0xff).\(address & 0xff)"
    }

    /// Sends the wake message three times to the console's discovery port.
    public func wake(host: String, ps5: Bool, registKey: [UInt8]) async throws {
        let message = Data(try Self.wakeMessage(ps5: ps5, registKey: registKey))
        let connection = try await Self.connectUDP(host: host, port: ps5 ? Self.ps5Port : Self.ps4Port, timeout: 3)
        do {
            for _ in 0..<3 { try await connection.send(message, timeout: 3) }
            await connection.close()
        } catch {
            await connection.close()
            throw error
        }
    }

    private static func searchUnicast(target: String, ps5: Bool, seconds: Double,
                                      stopWhen: @escaping @Sendable (PSHost) -> Bool) async throws -> [PSHost] {
        let connection = try await connectUDP(host: target, port: ps5 ? ps5Port : ps4Port, timeout: seconds)
        let message = Data(searchMessage(ps5: ps5))
        let sender = Task {
            do {
                while !Task.isCancelled {
                    try await connection.send(message, timeout: seconds)
                    try await Task.sleep(for: .milliseconds(500))
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw error
            }
        }
        let until = ContinuousClock.now.advanced(by: .seconds(seconds))
        var found: [PSHost] = []
        do {
            while ContinuousClock.now < until {
                let data = try await connection.receiveDatagram(timeout: PSNetworkConnection.seconds(until - .now))
                guard let host = parse(address: target, data: Array(data)) else { continue }
                store(host, in: &found)
                if stopWhen(host) { break }
            }
            sender.cancel()
            await connection.close()
            if case .failure(let error) = await sender.result, !(error is CancellationError) {
                if let network = error as? NWError, case .posix(.ECONNREFUSED) = network { return found }
                throw error
            }
            return found
        } catch {
            sender.cancel()
            await connection.close()
            let sent = await sender.result
            if Task.isCancelled { throw CancellationError() }
            if case .failure(let sendError) = sent, !(sendError is CancellationError) {
                if let network = sendError as? NWError, case .posix(.ECONNREFUSED) = network { return found }
                throw sendError
            }
            if error as? PSControlError == .timedOut { return found }
            // An unused generation's UDP port may report ECONNREFUSED while the other generation answers normally.
            if let network = error as? NWError, case .posix(.ECONNREFUSED) = network { return found }
            throw error
        }
    }

    /// The preferred local ports 9303..9319, then any port (OBS 1.2).
    private static func connectUDP(host: String, port: UInt16, timeout: Double) async throws -> PSNetworkConnection {
        for localPort in Array(UInt16(9303)...UInt16(9319)) + [0] {
            let connection = PSNetworkConnection(host: host, port: port, udp: true, localPort: localPort == 0 ? nil : localPort)
            do { try await connection.connect(timeout: timeout); return connection }
            catch {
                await connection.close()
                if let network = error as? NWError, case .posix(.EADDRINUSE) = network { continue }
                throw error
            }
        }
        throw PSDiscoveryError.socket(operation: "bind UDP", code: EADDRINUSE)
    }

    private static func store(_ host: PSHost, in found: inout [PSHost]) {
        let key = host.hostID ?? host.address
        if let index = found.firstIndex(where: { ($0.hostID ?? $0.address) == key }) { found[index] = host }
        else { found.append(host) }
    }

    /// A nonblocking UDP socket on the preferred local ports, allowed to broadcast when [broadcast].
    private static func datagramSocket(broadcast: Bool) throws -> Int32 {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { throw socketError("create broadcast socket", errno) }
        do {
            var enabled: Int32 = 1
            guard !broadcast || setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
                throw socketError("enable broadcast", errno)
            }
            let flags = fcntl(descriptor, F_GETFL)
            guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { throw socketError("nonblocking broadcast", errno) }
            for port in Array(UInt16(9303)...UInt16(9319)) + [0] {
                var local = sockaddr_in()
                local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                local.sin_family = sa_family_t(AF_INET)
                local.sin_port = port.bigEndian
                let result = withUnsafePointer(to: &local) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
                if result == 0 { return descriptor }
                if errno != EADDRINUSE { throw socketError("bind broadcast", errno) }
            }
            throw socketError("bind broadcast", EADDRINUSE)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    private static func send(socket: Int32, address: String, port: UInt16, bytes: [UInt8], broadcast: Bool) throws {
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = port.bigEndian
        guard inet_pton(AF_INET, address, &destination.sin_addr) == 1 else { throw PSDiscoveryError.invalidAddress }
        let sent = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(socket, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard sent != bytes.count else { return }
        // iOS and tvOS without the multicast entitlement refuse a broadcast as "no route to host"
        if broadcast, errno == EHOSTUNREACH { throw PSDiscoveryError.broadcastDenied }
        throw socketError(broadcast ? "send broadcast" : "send search", errno)
    }

    static func socketError(_ operation: String, _ code: Int32) -> PSDiscoveryError {
        code == EACCES || code == EPERM ? .broadcastDenied : .socket(operation: operation, code: code)
    }
}
