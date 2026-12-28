import DelosCore
import Testing
@testable import DelosHost

/// Which way a stream takes to the PC, and with it the size of its packets.
@Suite struct HostRouteTests {
    private func a(_ text: String) -> [UInt8] { IPBytes.parse(text)! }

    private func interface(_ name: String, mtu: Int = 1500, pointToPoint: Bool = false, _ address: String, _ prefix: Int) -> NetworkInterface {
        NetworkInterface(name: name, mtu: mtu, pointToPoint: pointToPoint, addresses: [.init(bytes: a(address), prefix: prefix)])
    }

    private var wifi: NetworkInterface { interface("en0", "192.168.1.20", 24) }

    private func location(_ host: String, from local: String, _ interfaces: [NetworkInterface]) -> StreamingLocation {
        HostRoute.location(host: a(host), local: a(local), interfaces: interfaces)
    }

    /// DELOS-apple#117: WireGuard with an MTU of 1420, the PC at a private address behind it.
    @Test func aPrivateAddressBehindATunnelIsRemote() {
        let wireGuard = interface("utun4", mtu: 1420, pointToPoint: true, "10.8.0.2", 32)
        #expect(location("192.168.50.10", from: "10.8.0.2", [wifi, wireGuard]) == .remote)
        // A PC at home stays local while the VPN is on for other addresses
        #expect(location("192.168.1.30", from: "192.168.1.20", [wifi, wireGuard]) == .local)
    }

    @Test func eachSignOfATunnelIsEnough() {
        #expect(HostRoute.isRemote(interface("en7", mtu: 1420, "10.0.0.2", 24)))
        #expect(HostRoute.isRemote(interface("en7", pointToPoint: true, "10.0.0.2", 32)))
        #expect(HostRoute.isRemote(interface("utun2", "10.0.0.2", 24)))
        // ZeroTier on a Mac: neither point to point nor a small MTU
        #expect(HostRoute.isRemote(interface("feth1234", mtu: 2800, "10.147.17.5", 24)))
        #expect(HostRoute.isRemote(interface("pdp_ip0", "10.33.1.2", 32)))
        #expect(!HostRoute.isRemote(wifi) && !HostRoute.isRemote(interface("en5", mtu: 9000, "10.0.0.2", 24)))
        #expect(!HostRoute.isRemote(interface("bridge100", mtu: 0, "172.20.10.1", 28)), "an unknown MTU says nothing")
    }

    /// A home router that announces its PPPoE line's MTU makes no tunnel of the network.
    @Test func aRoutersPPPoEMTUIsNoTunnel() {
        #expect(location("192.168.1.30", from: "192.168.1.20", [interface("en0", mtu: 1492, "192.168.1.20", 24)]) == .local)
        #expect(location("192.168.1.30", from: "192.168.1.20", [interface("en0", mtu: 1491, "192.168.1.20", 24)]) == .remote)
    }

    @Test func aPcInTheSameSubnetIsLocalWhateverItsAddress() {
        #expect(location("203.0.113.9", from: "203.0.113.5", [interface("en0", "203.0.113.5", 24)]) == .local)
        #expect(location("2001:db8::9", from: "2001:db8::5", [interface("en0", "2001:db8::5", 64)]) == .local)
    }

    @Test func aRemotePcGetsPacketsATunnelTakes() {
        let key = RemoteInputKey(key: [UInt8](repeating: 1, count: 16), iv: [UInt8](repeating: 0, count: 16))!
        func size(_ location: StreamingLocation) -> Int {
            StreamConfiguration(width: 1920, height: 1080, fps: 60, bitrateKbps: 20_000, streamingLocation: location, remoteInputKey: key).packetSize
        }
        #expect(size(.remote) == 1024 && size(.local) == 1392 && size(.automatic) == 1392)
    }

    @Test func theCoreDecidesTheRest() {
        #expect(location("203.0.113.9", from: "192.168.1.20", [wifi]) == .automatic)
        #expect(location("192.168.2.9", from: "192.168.1.20", [wifi]) == .automatic)
        #expect(location("192.168.1.30", from: "192.168.9.9", [wifi]) == .automatic, "no interface has that address")
        #expect(location("64:ff9b::c000:221", from: "2001:db8::5", [interface("en0", "2001:db8::5", 64)]) == .remote)
    }

    @Test func thisDevicesInterfacesAreRead() async throws {
        let all = try #require(NetworkInterface.current())
        #expect(all.allSatisfy { $0.name != "lo0" && $0.addresses.allSatisfy { $0.prefix <= $0.bytes.count * 8 } })
        #expect(all.contains { $0.mtu > 0 })
        // A name nobody has leaves the choice to the core
        #expect(await HostRoute.location(of: "delos.invalid") == .automatic)
    }
}
